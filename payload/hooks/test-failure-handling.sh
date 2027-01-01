#!/usr/bin/env bash
# Tests for lib/failure-handling.sh: the one predicate that decides whether added code HANDLES
# FAILURE (a catch, an except, a rescue, an error branch, a status check, a retry or a backoff).
#
# claude-config#1477. On 2026-10-21 a Bidspoke test file was flagged as "new retry or
# failure-handling logic" needing a failure path test. It held no such code: the lessons advisory
# matched the WORD retries in a mocked response's field name (`retries_assumed: 2`), and the file's
# only other candidate was a select option labelled 'Fail the run'. The predicate judges code
# constructs, with string literals and comments removed, and every gate that asks the question
# reads it (L261, L370), so these cases pin the predicate once rather than once per caller.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/test_bad_byte_locale.sh" || {
  echo "FAIL: $(basename "$0"): lib/test_bad_byte_locale.sh is missing, so its cases with a byte that is not UTF-8 have no locale to run under."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
BAD_BYTE_LOCALE="$(bad_byte_locale)"
LIB="$DIR/lib/failure-handling.sh"
# The checkout is found by the one shared test, lib/checkout-root.sh (claude-config#1567, #1663),
# which prints nothing for an installed copy or a copy inside some other repository.
REPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"

pass=0
fail=0
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [ -f "$LIB" ] && . "$LIB"; then
  pass=$((pass+1))
else
  fail=$((fail+1)); echo "FAIL: lib/failure-handling.sh is missing or does not source cleanly"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 1
fi

# Defined exactly once each: bash keeps the last definition without a word (claude-config#440).
for fn in fh_code_only fh_catch fh_retry fh_handles_failure fh_files; do
  n="$(grep -cE "^$fn\(\) \{" "$LIB")"
  if [ "$n" = "1" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $fn defined $n times in the lib, expected 1"; fi
done

# $1 predicate, $2 path, $3 the added lines, $4 what the case is.
fires() {
  printf '%s\n' "$3" > "$WORK/lines"
  if "$1" "$2" "$WORK/lines"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 should fire: $4"; fi
}
silent() {
  printf '%s\n' "$3" > "$WORK/lines"
  if "$1" "$2" "$WORK/lines"; then fail=$((fail+1)); echo "FAIL: $1 should stay silent: $4"; else pass=$((pass+1)); fi
}

# --- the case the issue reported: the test file's own wording ---------------------------------
# The two lines of apps/web/src/components/canvas/__tests__/LeadValidationConfig.carries-fields.test.tsx
# (Bidspoke PR #2630) that the flag was raised over: a mocked response's field, and a select option.
ISSUE_TEST='executions: {
  stepDurationStats: vi.fn().mockResolvedValue({
    p50: null, p95: null, p99: null, max_ms: null, sample_size: 0,
    window_days: 7, source: '"'"'history'"'"', subtype: null, retries_assumed: 2,
  }),
},
chooseOption(within(editor()).getByRole('"'"'combobox'"'"', { name: '"'"'If the lead has no value'"'"' }), '"'"'Fail the run'"'"')
expect(holders(onUpdate)).toEqual(['"'"'Renamed'"'"'])'
ISSUE_PATH='apps/web/src/components/canvas/__tests__/LeadValidationConfig.carries-fields.test.tsx'
silent fh_retry "$ISSUE_PATH" "$ISSUE_TEST" "the issue's test file: a fixture field named retries_assumed is data, not a retry"
silent fh_catch "$ISSUE_PATH" "$ISSUE_TEST" "the issue's test file has no catch"
silent fh_handles_failure "$ISSUE_PATH" "$ISSUE_TEST" "the issue's test file, wording and fixture data only"

# --- words in strings and comments are not code ----------------------------------------------
silent fh_handles_failure src/panel.tsx "const options = ['Fail the run', 'Skip the check', 'Retry later']" "option labels in a string"
silent fh_handles_failure src/panel.tsx "// on failure we retry with backoff, and catch (e) the rest" "a comment naming every construct"
silent fh_handles_failure src/panel.tsx "label = \"Retry, then catch (it) and back off\"; /* except: retry */" "a string and a block comment"
silent fh_handles_failure scripts/run.py "msg = 'except: retry with backoff'  # retry later" "a Python string and comment"
silent fh_handles_failure payload/hooks/x.sh 'echo "retry with exponential backoff later"   # catch (it)' "a shell message and comment"
silent fh_handles_failure README.md "Retry with backoff, catch (e) the error, except: nothing." "prose is not code"
silent fh_retry src/panel.tsx "const failures = rows.filter(r => r.failed).length" "the word fail in an identifier is not a retry"

# --- real constructs still fire, in source ------------------------------------------------------
fires fh_catch src/send.ts "try { await send() } catch (e) { return [] }" "a JS catch"
fires fh_catch src/send.ts "send().catch(err => log(err))" "a promise .catch("
fires fh_catch app/Sync.swift "} catch let error as URLError {" "a Swift catch let"
fires fh_catch app/Sync.swift "} catch {" "a bare Swift catch"
fires fh_catch tools/run.py "    except ValueError as e:" "a Python except"
fires fh_catch tools/run.py "except:" "a bare Python except"
fires fh_catch lib/worker.rb "rescue Timeout::Error => e" "a Ruby rescue"
fires fh_retry src/lib/fetch.ts "const backoff = attempt * 1000; await new Promise(r => setTimeout(r, backoff)); // retry" "a backoff in code"
fires fh_retry src/lib/fetch.ts "const res = await withRetry(() => fetch(url), { maxAttempts: 3 })" "a call to a retry helper"
fires fh_retry src/lib/fetch.ts "for (let i = 0; i < MAX_RETRIES; i++) {" "a retry loop bound"
fires fh_retry payload/hooks/fetch.sh 'out="$(mt_retry_read 3 2 sleep 30 "" reader)"' "a shell retry call inside a double quoted substitution"
fires fh_retry payload/hooks/fetch.sh 'while [ "$attempt" -lt 3 ]; do
  fetch_the_thing && break
  attempt=$(( attempt + 1 ))
  sleep $(( 2 ** attempt ))   # exponential backoff
done' "a shell retry loop whose retry words are only in its comment"
fires fh_retry src/config.ts "  retries_assumed: 2," "the same field in SOURCE is still counted: only test fixture data is exempt"
fires fh_handles_failure src/api.ts "if (!res.ok) throw new Error(res.statusText)" "a status check and a throw"
fires fh_handles_failure cmd/main.go "if err != nil {" "a Go error branch"
fires fh_handles_failure payload/hooks/x.sh 'git fetch -q origin || { echo "fetch failed" >&2; exit 1; }' "a shell error branch"
fires fh_handles_failure payload/hooks/x.sh 'if ! gh api "repos/$r" >/dev/null 2>&1; then' "a shell negated status check"

# A template literal nested inside another's ${...} closes where it closes, so the code after it is
# still read (measured: claude-config 9ed36c578 lost five real catches to the misread before this).
fires fh_catch payload/mods/a/hooks/register.ts 'if (r.exitCode !== 0) throw new Error(`could not be written: ${firstLine(r.stderr) || `exit ${r.exitCode}`}`)
}
try { await run() } catch (err) {' "a catch after a nested template literal"

# Added lines can begin INSIDE a docstring or a block comment opened above the hunk. Its closing
# quote or */ must not be read as an opening that swallows the code after it (measured:
# claude-config ef1291176 lost a real except that way), and its prose lines are not code.
fires fh_catch payload/hooks/lib/x.py '    passed over is appended to it as (its name, the text after it), for rtk_field."""
    if passed is not None:
        try:
            n = int(w)
        except ValueError:
            return ""' "a Python except after the tail of a docstring opened above"
fires fh_catch payload/hooks/lib/x.py '      it runs none of them, exit 0 either way.
    """
    try:
        go()
    except OSError:
        pass' "a Python except after a lone closing quote of a docstring opened above"
fires fh_catch src/x.ts ' * and it would retry the call with backoff here.
 */
export const go = () => run().catch(report)' "a catch after the tail of a block comment opened above"
silent fh_retry src/x.ts ' * and then we retry the call with backoff, which is the
 * whole point of this comment, opened above the hunk.' "the prose lines of a block comment opened above"
silent fh_retry payload/hooks/lib/x.py '    The caller retries with backoff, as the docstring above says."""
    return value' "the tail of a docstring that names a retry"

# --- real constructs still fire, in a TEST file ------------------------------------------------
fires fh_catch "$ISSUE_PATH" "try { render(<Panel />) } catch (e) { return null }" "a real catch in a test file"
fires fh_retry "$ISSUE_PATH" "await retry(() => expect(screen.getByText('Saved')).toBeVisible())" "a real retry call in a test file"
fires fh_retry payload/hooks/test-thing.sh 'while [ "$tries" -lt 5 ]; do retry_once && break; done' "a retry loop in a shell suite"
# The identifier scan reads the text after a retry word in pieces (claude-config#2249): a literal
# value that is a word, followed by another word, is not a fixture value ending its line, and a line
# holding the \001 byte the pieces are cut with is read by the old scan instead.
silent fh_retry "$ISSUE_PATH" "  retries: true," "a fixture key given the literal true"
fires fh_retry "$ISSUE_PATH" "  retries: true other" "a literal word followed by another word is not a fixture value ending the line"
fires fh_retry "$ISSUE_PATH" "  retries: 'S' + other" "a quoted fixture value followed by more code is not a fixture value"
fires fh_retry src/x.ts "$(printf 'const a\001b = 1; await retry(go)')" "a line holding a \\001 byte still finds its retry call"
silent fh_retry "$ISSUE_PATH" "$(printf '  \001x: 1, retries: 2,')" "a line holding a \\001 byte still exempts its fixture key"

# The shell backoff case above must fire on the CODE, not its comment: with the comment removed it
# still fires, and with only the comment it does not.
fires fh_retry payload/hooks/fetch.sh 'sleep $(( 2 ** attempt )); backoff=$((backoff * 2))' "shell backoff arithmetic"
silent fh_retry payload/hooks/fetch.sh 'sleep 1   # exponential backoff, retry' "the same words only in a comment"

# --- what the code only text keeps -----------------------------------------------------------------
# A non empty string keeps one placeholder, so `return "x"` never reads as the empty `return ""` the
# advisory's error path trigger looks for, while a really empty string stays empty.
code_is() {   # $1 path  $2 line  $3 expected  $4 what
  local got; got="$(printf '%s\n' "$2" | fh_code_only "$1")"
  if [ "$got" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $4: got [$got], expected [$3]"; fi
}
code_is src/a.ts "  } catch { return 'pass' }  // was 'fail'" "  } catch { return 'S' }  " "a non empty string keeps a placeholder, the comment goes"
code_is src/a.ts "  } catch { return '' }" "  } catch { return '' }" "an empty string stays empty"
code_is tools/x.py 'except OSError:  # "retry"' 'except OSError:  ' "a Python comment goes"
code_is payload/hooks/x.sh 'echo "retry $n in ${dir} via $(retry_cmd "a b")" # later' 'echo "$n${dir}$(retry_cmd "S")S" ' "shell keeps every expansion inside double quotes, a string inside a substitution read as at the top level"
code_is payload/hooks/x.sh "awk '{ print \$1 }' f" "awk '{ print \$1 }' f" "shell keeps single quoted programs as code"
code_is README.md "catch (e) { retry() }" "" "prose carries no code"

# claude-config#1540. A shell quoted string is a program only when the command it belongs to runs
# one (awk, sed, a shell or interpreter, eval, trap, ssh). Handed to any other command it is data:
# the #1477 push was told its suite "waits a fixed time" because its fixture arguments, in single
# quotes, say sleep, and the same arguments counted as retries for the same reason.
code_is payload/hooks/test-x.sh "silent fh_retry p.sh 'sleep 1   # exponential backoff, retry' \"the comment\"" "silent fh_retry p.sh 'S' \"S\"" "a single quoted argument to an ordinary command is data"
code_is payload/hooks/test-x.sh "R=\$(make_repo sleepy 'sleep 2' hooks/test-lock.sh)" "R=\$(make_repo sleepy 'S' hooks/test-lock.sh)" "a fixture handed to a helper inside a substitution is data"
code_is payload/hooks/x.sh "bash -c 'sleep 5; echo \"done\"' &" "bash -c 'sleep 5; echo \"done\"' &" "a program handed to bash -c stays code"
code_is payload/hooks/x.sh 'timeout 9 sh -c "sleep 5 || exit 1"' 'timeout 9 sh -c "sleep 5 || exit 1"' "a double quoted program handed to sh -c stays code"
code_is payload/hooks/x.sh "trap 'rm -rf \"\$W\"' EXIT" "trap 'rm -rf \"\$W\"' EXIT" "a trap's program stays code"
code_is payload/hooks/x.sh "printf '%s\\n' \"\$x\" | /usr/bin/python3 -c 'import time; time.sleep(2)'" "printf 'S' \"\$x\" | /usr/bin/python3 -c 'import time; time.sleep(2)'" "each command of a pipeline is judged on its own, an interpreter by its path too"
code_is payload/hooks/x.sh "echo 'a\\' sleep 5" "echo 'S' sleep 5" "a backslash does not escape inside shell single quotes"
# claude-config#3071. Two shell strings the reader misread, so a fixture inside them read as code: the
# lessons advisory raised L5, L7 and L9 on every push touching the line below, a fixture its own
# suite hands to the gate. A command substitution inside double quotes was copied whole, so the
# strings inside it stayed code; it is now read as a command of its own, exactly as at the top
# level. And an ANSI C string, $'...', escapes its quote with a backslash, where a plain single
# quoted string does not, so its first \' ended it and the rest of the fixture read as code.
code_is payload/hooks/test-x.sh "R=\$(make_repo x \"\$(printf '# note\\nrm -rf /var/data/customers\\n')\" scripts/clean.sh)" "R=\$(make_repo x \"\$(printf 'S')\" scripts/clean.sh)" "a fixture handed to printf inside a quoted substitution is data"
code_is payload/hooks/x.sh "out=\"\$(bash -c 'sleep 5') done\"" "out=\"\$(bash -c 'sleep 5')S\"" "a program handed to bash inside a quoted substitution stays code"
code_is payload/hooks/x.sh 'n="$((a + (b * 2))) items"' 'n="$((a + (b * 2)))S"' "an arithmetic expansion inside double quotes is still kept whole"
# Read with read, never $(cat <<...): the bash the Mac ships rewrites a dollar quote inside a
# heredoc held in a command substitution, so the line would not reach the reader as written.
IFS= read -r ANSI_FIXTURE <<'LINE'
fix=$'trap \'rm -rf "$W"\' EXIT\nsleep 5' ; next
LINE
IFS= read -r ANSI_PROGRAM <<'LINE'
bash -c $'sleep 5\n\'x\''
LINE
code_is payload/hooks/test-x.sh "$ANSI_FIXTURE" "fix=\$'S' ; next" "an ANSI C string escapes its quote with a backslash"
code_is payload/hooks/x.sh "$ANSI_PROGRAM" "$ANSI_PROGRAM" "an ANSI C program handed to bash stays code"
# A line can CLOSE a single quoted program opened above the hunk. Its quote then reads as an opening
# that never closes, and what follows it is the code that runs the program (measured: claude-config
# #1516 test-check-add-scope.sh lost `RC=$?` that way). An unclosed single quote keeps its text as code.
code_is payload/hooks/test-x.sh "' \"\$1\" | env S=1 bash \"\$HOOK\" 2>&1)\"; RC=\$?" "' \"\$1\" | env S=1 bash \"\$HOOK\" 2>&1)\"; RC=\$?" "the rest of a line closing a program opened above stays code"
fires fh_handles_failure payload/hooks/test-x.sh "' \"\$f\" > \"\$out\" || exit 1" "an error branch after the close of an awk program opened above"

# --- the diff reader every gate calls --------------------------------------------------------------
cat > "$WORK/diff" <<'DIFF'
diff --git a/src/send.ts b/src/send.ts
--- a/src/send.ts
+++ b/src/send.ts
@@ -1,0 +2,3 @@
+try {
+  await send()
+} catch (e) { report(e) }
diff --git a/apps/web/src/components/canvas/__tests__/LeadValidationConfig.carries-fields.test.tsx b/apps/web/src/components/canvas/__tests__/LeadValidationConfig.carries-fields.test.tsx
--- /dev/null
+++ b/apps/web/src/components/canvas/__tests__/LeadValidationConfig.carries-fields.test.tsx
@@ -0,0 +1,2 @@
+    window_days: 7, source: 'history', subtype: null, retries_assumed: 2,
+chooseOption(within(editor()).getByRole('combobox', { name: 'If the lead has no value' }), 'Fail the run')
diff --git a/src/old.ts b/src/old.ts
--- a/src/old.ts
+++ b/src/old.ts
@@ -3,1 +3,1 @@
-} catch (e) { return [] }
+} finally { done() }
diff --git a/payload/hooks/poll.sh b/payload/hooks/poll.sh
--- a/payload/hooks/poll.sh
+++ b/payload/hooks/poll.sh
@@ -9,0 +10,1 @@
+  delay=$(( delay * 2 ))  # backoff
+  mt_retry_read 3 2 sleep
DIFF
got="$(fh_files < "$WORK/diff" | tr '\n' ' ')"
want="src/send.ts payload/hooks/poll.sh "
if [ "$got" = "$want" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: fh_files listed [$got], expected [$want]"; fi

# A path with a space: git ends its +++ line with a tab, which is not part of the name, so the
# file is named once, without the tab, and read as the shell its extension says (claude-config#4969).
SPACE_REPO="$WORK/space-repo"
git init -q "$SPACE_REPO"
git -C "$SPACE_REPO" config user.email t@example.com; git -C "$SPACE_REPO" config user.name tester
git -C "$SPACE_REPO" config commit.gpgsign false
printf 'echo start\n' > "$SPACE_REPO/my script.sh"
git -C "$SPACE_REPO" add "my script.sh"; git -C "$SPACE_REPO" commit -qm base
printf 'echo start\n  delay=$(( delay * 2 ))  # backoff\n  mt_retry_read 3 2 sleep\n' > "$SPACE_REPO/my script.sh"
git -C "$SPACE_REPO" diff > "$WORK/spacediff"
if grep -q $'^+++ b/my script.sh\t$' "$WORK/spacediff"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #4969 the fixture's git diff did not end the +++ line of a path with a space with a tab, so the case below measures nothing"; fi
got="$(fh_files < "$WORK/spacediff")"
if [ "$got" = "my script.sh" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #4969 fh_files listed [$(printf '%q' "$got")] for a path with a space, expected [my script.sh]"; fi

# FH_STOP names a function asked before each path: answering 0, the reading stops with status 3
# and nothing past it is listed; answering 1, the list is the whole one and the status 0.
fh_stop_now() { return 0; }
fh_stop_never() { return 1; }
got="$(FH_STOP=fh_stop_now fh_files < "$WORK/diff")"; rc=$?
if [ "$rc" = 3 ] && [ -z "$got" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #4969 with FH_STOP answering stop, fh_files exited $rc and listed [$got], expected exit 3 and nothing"; fi
got="$(FH_STOP=fh_stop_never fh_files < "$WORK/diff" | tr '\n' ' ')"
if [ "$got" = "src/send.ts payload/hooks/poll.sh " ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #4969 with FH_STOP answering go on, fh_files listed [$got]"; fi

# Runnable as a command too, for callers that are not shell (the review runner).
got="$(bash "$LIB" files < "$WORK/diff" | tr '\n' ' ')"
if [ "$got" = "$want" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: 'failure-handling.sh files' listed [$got], expected [$want]"; fi
# The lessons review's input carries whole files after the diff, each headed `===== FULL FILE`
# (lib/ar-review-diff.sh). Their lines are not added lines, even one that happens to begin with +.
cat > "$WORK/fulldiff" <<'FULL'
diff --git a/src/clean.ts b/src/clean.ts
--- a/src/clean.ts
+++ b/src/clean.ts
@@ -1,0 +2,1 @@
+export const b = 2


===== FULL FILE at abc1234: src/clean.ts =====
export const a = 1
+  } catch (e) { return [] }


===== FULL FILE at abc1234: payload/hooks/test-thing.sh =====
cat > "$WORK/diff" <<'DIFF'
diff --git a/src/send.ts b/src/send.ts
+++ b/src/send.ts
+} catch (e) { report(e) }
DIFF
FULL
got="$(bash "$LIB" files < "$WORK/fulldiff" | tr '\n' ' ')"
if [ -z "$got" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: a FULL FILE section after the diff was read as added lines: listed [$got]"; fi
got="$(printf '' | bash "$LIB" files; echo "rc=$?")"
if [ "$got" = "rc=0" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: an empty diff lists nothing and exits 0, got [$got]"; fi

# --- the review runner's context line, in each of its three outcomes ----------------------------
# Named files, none, and a lib that cannot be read, which must say so rather than read as "none"
# (L11): an unreadable list is not a finding that nothing handles failure.
printf '' > "$WORK/empty.diff"
review_line() {   # $1 diff file  $2 a lib path to use instead, or empty
  python3 -B - "$DIR/lib/ai-review-run.py" "$1" "$2" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("air", sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
if sys.argv[3]:
    m.FAILURE_LIB = sys.argv[3]
print(m.failure_line(sys.argv[2]))
PY
}
line="$(review_line "$WORK/diff" "")"
case "$line" in
  *"strings and comments removed: src/send.ts, payload/hooks/poll.sh. Only these files"*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: the review line names the failure handling files, got: $line" ;;
esac
line="$(review_line "$WORK/empty.diff" "")"
case "$line" in
  *"strings and comments removed: none. No file in this diff"*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: the review line says none for a diff with no failure handling, got: $line" ;;
esac
line="$(review_line "$WORK/diff" "$WORK/no-such-lib.sh")"
case "$line" in
  *"could not be read"*"judge failure handling from the code itself"*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: an unreadable lib is said to be unreadable, not read as none, got: $line" ;;
esac
case "$line" in
  *"none."*) fail=$((fail+1)); echo "FAIL: an unreadable lib was reported as none" ;;
  *) pass=$((pass+1)) ;;
esac

# --- one predicate: nothing else in payload carries its own copy (L613) -------------------------
# The class this issue came from is a failure question answered by a hand written word list. A new
# alternation of the failure words in a regex anywhere outside the lib is a second copy, and a second
# copy drifts (L370). Suites, rule text and docs are exempt: they quote the words, they do not decide.
copies="$(grep -r -n -E -i 'retr(y|ies)[|]|[|]backoff|catch\[\[:space:\]\]|except\[\[:space:\]' "$REPO/payload" \
  --include='*.sh' --include='*.py' --include='*.ts' --include='*.js' --include='*.mjs' 2>/dev/null \
  | grep -v -E '/(test-[^/]*|[^/]*\.test\.[a-z]+|[^/]*_tests?\.py)[:]' \
  | grep -v -E '/tests/' \
  | grep -v -F "$LIB:")"
# Outside a checkout there is no payload to read, and the empty grep above would read as a clean
# tree (L98): said as unmeasured instead (claude-config#1663, which found it while giving this
# suite the shared checkout test).
if [ -z "$REPO" ]; then
  echo "SUITE-PART-UNMEASURED $DIR/.. is not the payload of a claude-config checkout, so the payload was not read for a second failure word list"
elif [ -z "$copies" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: a failure handling word list outside lib/failure-handling.sh (call the lib instead):"; printf '%s\n' "$copies"; fi
# And the guard is real: it finds the shape it is looking for when one is planted (L1).
mkdir -p "$WORK/payload/hooks"
printf '%s\n' "RE='(retry|retries|backoff)'" > "$WORK/payload/hooks/new-gate.sh"
planted="$(grep -r -n -E -i 'retr(y|ies)[|]|[|]backoff|catch\[\[:space:\]\]|except\[\[:space:\]' "$WORK/payload" --include='*.sh')"
if [ -n "$planted" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: the copy guard did not find a planted word list"; fi

# A byte that is not UTF-8 on a line ABOVE the code (claude-config#1900). Under a UTF-8 locale macOS
# awk stops with an error at the first pattern that scans such a byte, so the catch below it was
# never read and the file was not listed: the test gate then never asked for a failure path test.
bad_byte_measured awk "#1900 fh_files and fh_catch past a byte that is not UTF-8" || true
printf -- '--- /dev/null\n+++ b/src/byte.ts\n@@ -0,0 +1,3 @@\n+// caf\xff note\n+try { await send() }\n+catch (e) { return [] }\n' > "$WORK/bytediff"
got="$(LC_ALL="$BAD_BYTE_LOCALE" fh_files < "$WORK/bytediff" | tr '\n' ' ')"
if [ "$got" = "src/byte.ts " ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: with a byte that is not UTF-8 above it, fh_files listed [$got], expected [src/byte.ts ]"; fi
printf '// caf\xff note\ncatch (e) { return [] }\n' > "$WORK/bytelines"
if LC_ALL="$BAD_BYTE_LOCALE" fh_catch src/byte.ts "$WORK/bytelines"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: fh_catch should fire below a byte that is not UTF-8"; fi

cat > "$WORK/long-line.py" <<'PY'
import os, resource, signal, statistics, subprocess
lib = os.environ["FH_LIB"]
GROWTH = 4            # the large line is this many times the small one
LIMIT = 8.0           # linear grows about 4 times and quadratic about 16; 8 is the geometric middle
SAMPLES = 3           # every reading is a median (L656)
STARVED = 2.0         # seconds for a one line diff: past this the machine is too loaded to time
SMALL_CEILING = 100   # a small line taking this many startups is super linear on its own
DOUBLINGS = 3         # how often a small line too quick to time is doubled

def diff(path, lines):
    return ("diff --git a/%s b/%s\nnew file mode 100644\n--- /dev/null\n+++ b/%s\n@@ -0,0 +1,%d @@\n"
            % (path, path, path, len(lines))) + "".join("+" + l + "\n" for l in lines)

def string_case(size):
    piece = '<div class=\\"card\\" data-id=\\"row\\"><p>Tuesday 4 November, 10:30 at the studio.</p></div> '
    body = (piece * (size // len(piece) + 1))[:size]
    return "design/settled.html", ['<script>', 'var DR_TEMPLATE = "' + body + '";', 'throw new Error("no frame");']

def code_case(size):
    stmts = ";".join("a%d=b%d+c%d" % (i, i, i) for i in range(size // 8 + 1))[:size].rsplit(";", 1)[0]
    return "src/min.js", [stmts + ";retryLater();"]

def shell_case(size):
    words = " ".join('a%d "b%d"' % (i, i) for i in range(size // 8 + 1))[:size].rsplit(" ", 1)[0]
    return "payload/hooks/long.sh", ["printf %s " + words + "; retry_later"]

class Wrong(Exception):
    pass

class Stalled(Exception):
    pass

def processor_seconds():
    used = resource.getrusage(resource.RUSAGE_CHILDREN)
    return used.ru_utime + used.ru_stime

def seconds_of(spent):
    days, _, rest = spent.rpartition("-")
    total = 0.0
    for part in rest.split(":"):
        total = total * 60 + float(part)
    return total + 86400 * int(days or 0)

PROC = os.environ.get("FH_PROC") or "/proc"

def listed_seconds(leader):
    ticks = 0
    for name in os.listdir(PROC):
        if not name.isdigit() or int(name) == leader:
            continue
        try:
            with open(os.path.join(PROC, name, "stat"), "rb") as record:
                fields = record.read().rpartition(b")")[2].split()
        except (FileNotFoundError, ProcessLookupError):
            continue
        if int(fields[2]) == leader:
            ticks += int(fields[11]) + int(fields[12])
    return ticks / os.sysconf("SC_CLK_TCK")

def unreaped_seconds(leader):
    if os.path.isdir(PROC):
        return listed_seconds(leader)
    table = subprocess.run(["ps", "ax", "-o", "pid=,pgid=,time="], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                           env=dict(os.environ, LC_ALL="C"), timeout=30, check=True).stdout.decode()
    rows = [row.split() for row in table.splitlines()]
    return sum(seconds_of(row[2]) for row in rows if int(row[1]) == leader and int(row[0]) != leader)

def signal_group(leader, sent):
    try:
        os.killpg(leader, sent)
    except OSError:
        pass

def run(text, limit):
    clock = float(os.environ.get("FH_CLOCK_BACKSTOP") or 10 + 5 * limit)
    before = processor_seconds()
    p = subprocess.Popen(["bash", "-c", '. "$1" && fh_files', "fh", lib], stdin=subprocess.PIPE,
                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, start_new_session=True)
    try:
        out, _ = p.communicate(text.encode(), timeout=clock)
    except subprocess.TimeoutExpired:
        signal_group(p.pid, signal.SIGSTOP)
        looked = processor_seconds()
        try:
            unreaped = unreaped_seconds(p.pid)
        except (OSError, ValueError, IndexError, subprocess.SubprocessError) as e:
            raise Wrong("a scan was stopped after %.1f s by the clock and the processor time of the programs it started could not be read (%s)"
                        % (clock, e))
        finally:
            before += processor_seconds() - looked
            signal_group(p.pid, signal.SIGKILL)
            p.communicate()
        used = processor_seconds() - before + unreaped
        if used > limit:
            return None, None
        raise Stalled("a scan was stopped after %.1f s by the clock having used %.2f s of the %.2f s of processor time it may take"
                      % (clock, used, limit))
    took = processor_seconds() - before
    return (took if took <= limit else None), out.decode(errors="replace").split()

def scan(case, size, limit):
    path, lines = case(size)
    took, got = run(diff(path, lines), limit)
    if took is not None and got != [path]:
        raise Wrong("a %d character line listed %s, expected [%s], so the scan did not read it to its end" % (size, got, path))
    return took

def sample(case, size):
    try:
        return timed(case, size)
    except Stalled as e:
        return "stalled", str(e)

def timed(case, size):
    startup = scan(case, 100, 30)
    if startup is None or startup > STARVED:
        return "starved", "a one line diff took over %.1f s to scan" % STARVED
    small = scan(case, size, SMALL_CEILING * startup)
    if small is None:
        return "small", "took over %.1f s, a hundred times the %.3f s a one line diff takes" % (SMALL_CEILING * startup, startup)
    net = small - startup
    if net <= 0:
        return "starved", "it scanned no slower than a one line diff"
    large = scan(case, GROWTH * size, startup + LIMIT * net)
    if large is None:
        return "over", "took over %.1f s, more than %d times the %.3f s its quarter took past startup" % (startup + LIMIT * net, LIMIT, net)
    return "ratio", (large - startup) / net, net, startup

BASE = {"string": 100_000, "code": 50_000, "shell": 50_000}
for case in (string_case, code_case, shell_case):
    name = case.__name__.replace("_case", "")
    if os.environ.get("FH_CASE", name) != name:
        continue
    size = BASE[name]
    seen = {"starved": [], "stalled": [], "small": [], "over": [], "ratio": []}
    try:
        while True:
            got = sample(case, size)
            # A small line quicker than startup measures noise, so it is doubled before any reading
            # counts (L101); a quadratic scan never takes this branch, it is slow at the base size.
            if got[0] == "ratio" and not any(seen.values()) and got[2] < max(got[3], 0.05) \
                    and size < BASE[name] * 2 ** DOUBLINGS:
                size *= 2
                continue
            seen[got[0]].append(got[1])
            # The median of SAMPLES readings is settled once a majority agrees.
            done = [k for k, v in seen.items() if len(v) * 2 > SAMPLES]
            if done or sum(len(v) for v in seen.values()) == SAMPLES:
                break
    except Wrong as e:
        print("FAIL %s: %s" % (name, e))
        continue
    verdict = done[0] if done else "starved"
    if verdict == "ratio":
        print("OK %s grew %.1f times for %d times the bytes, %d to %d characters (median of %d readings)"
              % (name, statistics.median(seen["ratio"]), GROWTH, size, GROWTH * size, len(seen["ratio"])))
    elif verdict == "over":
        print("FAIL a %s line of %d characters %s: the scan is super linear in a long line" % (name, GROWTH * size, seen["over"][-1]))
    elif verdict == "small":
        print("FAIL a %s line of %d characters %s: the scan is super linear in a long line" % (name, size, seen["small"][-1]))
    elif verdict == "stalled":
        print("STALLED the %s line could not be timed, %s, so this machine is too loaded to time a long line" % (name, seen["stalled"][-1]))
    else:
        print("STARVED the %s line could not be timed, %s, so this machine is too loaded to time a long line" % (name, (seen["starved"] or ["the readings disagreed"])[-1]))
PY
long_lines="$(FH_LIB="$LIB" python3 "$WORK/long-line.py")"
[ -n "$long_lines" ] || { fail=$((fail+1)); echo "FAIL: the long line timing printed no verdict at all, so it never ran to an answer"; }
while IFS= read -r verdict; do
  case "$verdict" in
    '') ;;
    OK*) pass=$((pass+1)) ;;
    STARVED*) echo "SUITE-PART-UNMEASURED ${verdict#STARVED }" ;;
    STALLED*) echo "SUITE-PART-UNMEASURED ${verdict#STALLED }" ;;
    *) fail=$((fail+1)); echo "FAIL: ${verdict#FAIL }" ;;
  esac
done <<VERDICTS
$long_lines
VERDICTS

printf '%s\n' 'fh_files() { local text; text="$(cat)"; [ "${#text}" -lt 5000 ] || sleep "${FAKE_HANG_S:-300}"; LC_ALL=C sed -n "s|^+++ b/||p" <<< "$text"; }' > "$WORK/stalled-lib.sh"
stalled="$(FH_LIB="$WORK/stalled-lib.sh" FH_CLOCK_BACKSTOP=1 python3 "$WORK/long-line.py")"
case "$stalled" in
  *"super linear"*|*FAIL*) fail=$((fail+1)); echo "FAIL: a scan the clock stopped, having used next to none of its processor time, is reported as a slow scan and not as a machine too loaded to time: ${stalled:0:400}" ;;
  *) pass=$((pass+1)) ;;
esac
if [ "$(LC_ALL=C grep -c '^STALLED ' <<< "$stalled")" = 3 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: each of the three long lines should be said as stopped by the clock in words of its own, got: ${stalled:0:400}"; fi

cat > "$WORK/spinning-lib.sh" <<'SPIN'
fh_files() {
  local text spinner
  IFS= read -r -d '' text
  if [ "${#text}" -ge 5000 ]; then
    ulimit -t 20
    for spinner in 1 2 3 4 5 6 7 8; do awk 'BEGIN { while (1) n++ }' & done
    wait
  fi
  text="${text#*+++ b/}"
  printf '%s\n' "${text%%$'\n'*}"
}
SPIN
spinning="$(FH_LIB="$WORK/spinning-lib.sh" FH_CLOCK_BACKSTOP=2 FH_CASE=shell python3 "$WORK/long-line.py")"
case "$spinning" in
  "FAIL a shell line of "*"super linear"*) pass=$((pass+1)) ;;
  STARVED*) echo "SUITE-PART-UNMEASURED a scan the clock stopped while the programs it started were spinning: ${spinning#STARVED }" ;;
  STALLED*) echo "SUITE-PART-UNMEASURED a scan the clock stopped while the programs it started were spinning: ${spinning#STALLED }" ;;
  *) fail=$((fail+1)); echo "FAIL: a scan the clock stopped while the programs it started were still using the processor should be reported as a slow scan, got: ${spinning:0:400}" ;;
esac

cat > "$WORK/proc-lib.sh" <<'PROC'
fh_files() {
  local text
  IFS= read -r -d '' text
  if [ "${#text}" -ge 5000 ]; then
    mkdir -p "$FH_PROC/4242" "$FH_PROC/$$" "$FH_PROC/self"
    printf '%s (bash) S 1 %s %s 0 -1 0 0 0 0 0 90000 0 0 0 20 0 1 0 1\n' "$$" "$$" "$$" > "$FH_PROC/$$/stat"
    case "$FH_PROC_ROW" in
      group) printf '4242 (a scan) of :-) it) R 1 %s %s 0 -1 0 0 0 0 0 40000 20000 0 0 20 0 1 0 1\n' "$$" "$$" > "$FH_PROC/4242/stat" ;;
      other) printf '4242 (a scan) of :-) it) R 1 1 1 0 -1 0 0 0 0 0 40000 20000 0 0 20 0 1 0 1\n' > "$FH_PROC/4242/stat" ;;
      cut) printf '4242 (awk) R 1\n' > "$FH_PROC/4242/stat" ;;
    esac
    sleep 60
  fi
  text="${text#*+++ b/}"
  printf '%s\n' "${text%%$'\n'*}"
}
PROC
proc_row() {
  local said
  rm -rf "$WORK/proc"
  mkdir "$WORK/proc"
  said="$(FH_LIB="$WORK/proc-lib.sh" FH_PROC="$WORK/proc" FH_PROC_ROW="$1" FH_CLOCK_BACKSTOP=1 FH_CASE=shell python3 "$WORK/long-line.py")"
  case "$said" in
    STARVED*) echo "SUITE-PART-UNMEASURED $4: ${said#STARVED }" ;;
    "$2"*"$3"*) pass=$((pass+1)) ;;
    *) fail=$((fail+1)); echo "FAIL: $4, got: ${said:0:400}" ;;
  esac
}
proc_row group "FAIL a shell line of " "super linear" "where the system lists its programs in a folder, the processor time of a stopped scan's programs is read from it, the program's name holding spaces and brackets"
proc_row other "STALLED the shell line" "" "the time of a program in another group, and of the scan's own shell, is not counted as the stopped scan's"
proc_row cut "FAIL shell: " "could not be read" "a program's record that ends before its times is said as a time that could not be read, never as none used"

mkdir "$WORK/ps-bin"
cat > "$WORK/ps-bin/ps" <<'PS'
#!/bin/bash
listed="$("$FH_REAL_PS" ax -o pid=,ppid=,pgid=)" || exit 1
group="$(awk -v caller="$PPID" 'led == "" && $2 == caller && $1 == $3 { led = $1 } END { print led }' <<< "$listed")"
[ -n "$group" ] || exit 1
printf '%s %s 0:00.01\n4242 %s 10:00.00\n4243 1 10:00.00\n' "$group" "$group" "$group"
PS
chmod +x "$WORK/ps-bin/ps"
real_ps="$(command -v ps)"
tabled="$(PATH="$WORK/ps-bin:$PATH" FH_REAL_PS="$real_ps" FH_PROC="$WORK/no-such-proc" FH_LIB="$WORK/stalled-lib.sh" FH_CLOCK_BACKSTOP=1 FH_CASE=shell python3 "$WORK/long-line.py")"
case "$tabled" in
  "FAIL a shell line of "*"super linear"*) pass=$((pass+1)) ;;
  STARVED*) echo "SUITE-PART-UNMEASURED where the system lists its programs in no folder, the processor time of a stopped scan's programs is read from the table ps prints: ${tabled#STARVED }" ;;
  *) fail=$((fail+1)); echo "FAIL: where the system lists its programs in no folder, the processor time of a stopped scan's programs is read from the table ps prints, got: ${tabled:0:400}" ;;
esac

# Every gate that asks the question reads the lib (L261): the advisory, the push gate, the review.
for caller in lessons-advisory.sh require-tests-before-push.sh lib/ai-review-run.py; do
  if grep -q 'failure-handling.sh' "$DIR/$caller"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $caller does not read lib/failure-handling.sh"; fi
done

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
