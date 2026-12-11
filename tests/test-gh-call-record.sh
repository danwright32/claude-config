#!/usr/bin/env bash
# payload/hooks/lib/gh-call-record.sh records every gh a suite's code runs with the file that
# started it, and tools/gh-call-check.py holds those calls against what tools/gh-bulk-scan.py
# --callers sees, naming each call it does not list as a miss (claude-config#4946). Here both run on
# a throwaway repository whose code runs a stand-in gh: a planted call in each shape the scan was
# blind to is listed, and a call the scan cannot see is named as a miss, seen to fail before the
# repository without it is seen to pass (L1). Nothing here runs the real gh.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RECORDER="$ROOT/payload/hooks/lib/gh-call-record.sh"
CHECK="$ROOT/tools/gh-call-check.py"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
check(){ if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:3000}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (should not contain '$2')"; echo "  actual: ${3:0:3000}"; fi; }
check_eq(){ if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (expected '$2', got '$3')"; fi; }

if ! command -v node > /dev/null 2>&1; then
  echo "FAIL: node is not on PATH, so the JavaScript and TypeScript callers cannot be run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

# A stand-in gh that says what it was asked, passes its standard input on and exits as told.
mkdir -p "$WORK/bin"
cat > "$WORK/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "stand-in: $*"
if [ "${1:-}" = stdin ]; then cat; fi
exit "${STAND_IN_EXIT:-0}"
SH
chmod +x "$WORK/bin/gh"

# The repository: code that runs gh, each in a file of its own.
FIX="$WORK/repo"
mkdir -p "$FIX/bin" "$FIX/mods" "$FIX/tests"
cat > "$FIX/bin/seen.sh" <<'SH'
#!/usr/bin/env bash
gh issue comment 1 --body hi
SH
# The three shapes the scan was blind to: gh through a variable holding it, gh later in the list
# behind a word holding brackets, and Array.from's callback with a type argument.
cat > "$FIX/bin/variable.js" <<'JS'
const { spawnSync } = require('child_process')
const bin = process.env.READER_BIN || 'gh'
for (const n of [1]) spawnSync(bin, ['api', `repos/a/b/issues/${n}`], { stdio: 'inherit' })
JS
cat > "$FIX/bin/later.js" <<'JS'
const { spawnSync } = require('child_process')
const tokens = ['t1']
for (const n of [1]) spawnSync('env', [`GH_HOST=${tokens[0]}`, 'gh', 'pr', 'view', String(n)], { stdio: 'inherit' })
JS
cat > "$FIX/mods/typed.ts" <<'TS'
import { spawnSync } from 'node:child_process'
Array.from<number, unknown>([1], n => spawnSync('gh', ['issue', 'view', String(n)], { stdio: 'inherit' }))
TS
# A call the scan cannot see: gh's name and words both built apart from where it is run.
cat > "$FIX/bin/apart.js" <<'JS'
const { spawnSync } = require('child_process')
const program = process.env.READER_PROGRAM
const words = ['api', 'repos/a/b/pulls']
spawnSync(program, words, { stdio: 'inherit' })
JS
# A file the scan sees run gh for one word, which really runs it for another.
cat > "$FIX/bin/mixed.sh" <<'SH'
#!/usr/bin/env bash
gh issue view 1
reader="${READER_PROGRAM:-gh}"
"$reader" api repos/a/b/pulls
SH
cat > "$FIX/tests/test-own.sh" <<'SH'
#!/usr/bin/env bash
gh pr list
SH
chmod +x "$FIX/bin/seen.sh" "$FIX/bin/mixed.sh" "$FIX/tests/test-own.sh"
git -C "$FIX" init -q
git -C "$FIX" add -A

REC="$WORK/calls.rec"
# rec <command...>: runs it as a suite would under run-all-tests' recording.
rec(){ BASH_ENV="$RECORDER" GH_CALL_RECORD="$REC" GH_CALL_RECORD_ROOT="$FIX" PATH="$WORK/bin:$PATH" READER_PROGRAM=gh "$@"; }

# 1. The recorder changes nothing a stand-in does: its output, its exit, its standard input.
out="$(rec bash "$FIX/bin/seen.sh")"; rc=$?
check "the stand-in's output passes through" "stand-in: issue comment 1 --body hi" "$out"
check_eq "and its exit" 0 "$rc"
out="$(printf 'piped\n' | rec gh stdin)"
check "its standard input reaches it" "piped" "$out"
out="$(STAND_IN_EXIT=3 rec gh api x)"; rc=$?
check_eq "a stand-in's failing exit passes through" 3 "$rc"
out="$(rec bash -c 'false; echo "status $?"; echo "args $0"' named)"
check "a bash that is not gh runs as it did, its status and \$0 its own" "status 1"$'\n'"args named" "$out"
check_eq "and records nothing" 3 "$(wc -l < "$REC" | tr -d ' ')"
out="$(BASH_ENV="$RECORDER" GH_CALL_RECORD_ROOT="$FIX" PATH="$WORK/bin:$PATH" bash "$FIX/bin/seen.sh")"
check "with no record file named it still runs" "stand-in: issue comment" "$out"
check_eq "and writes nowhere" 3 "$(wc -l < "$REC" | tr -d ' ')"

# 2. Each call is recorded with the file that started it.
: > "$REC"
rec bash "$FIX/bin/seen.sh" > /dev/null
rec node "$FIX/bin/variable.js" > /dev/null
rec node "$FIX/bin/later.js" > /dev/null
rec node --experimental-strip-types --no-warnings "$FIX/mods/typed.ts" > /dev/null
rec bash "$FIX/tests/test-own.sh" > /dev/null
check_eq "one record a call" 5 "$(wc -l < "$REC" | tr -d ' ')"
recorded="$(tr '\036\037' '><' < "$REC")"
check "naming the node file that ran gh" "node $FIX/bin/variable.js" "$recorded"
check "behind env, the program that ran gh in its place" "node $FIX/bin/later.js" "$recorded"
check "with its words" "<pr<view<1" "$recorded"

# 3. The check: every call listed passes, and the three shapes are each listed.
out="$(python3 "$CHECK" "$FIX" "$REC" 2>&1)"; rc=$?
check_eq "calls the scan lists pass" 0 "$rc"
check "and are counted" "5 gh calls recorded: 4 listed by the scan, 0 misses, 1 made by test code" "$out"
check "a test's own call is named as test code" "tests/test-own.sh" "$out"

# 4. A call the scan cannot see is named as a miss, with its file and its word.
rec node "$FIX/bin/apart.js" > /dev/null
rec bash "$FIX/bin/mixed.sh" > /dev/null
out="$(python3 "$CHECK" "$FIX" "$REC" 2>&1)"; rc=$?
check_eq "a call the scan does not list fails the check" 1 "$rc"
check "naming the file and the word it ran gh with" "MISS: bin/apart.js ran gh api" "$out"
check "a file seen running gh for another word is a miss for this one" "MISS: bin/mixed.sh ran gh api" "$out"
check_not "a listed file is not named a miss" "MISS: bin/seen.sh" "$out"
check_not "nor any of the three shapes" "MISS: bin/variable.js" "$out"
check_not "behind env" "MISS: bin/later.js" "$out"
check_not "or in Array.from" "MISS: mods/typed.ts" "$out"

# 5. Code run from a copy outside the repository is matched to the file it copies.
mkdir -p "$WORK/home/.claude/bin"
cp "$FIX/bin/apart.js" "$WORK/home/.claude/bin/apart.js"
: > "$REC"
rec node "$WORK/home/.claude/bin/apart.js" > /dev/null
out="$(python3 "$CHECK" "$FIX" "$REC" 2>&1)"; rc=$?
check "a copy's call is named by the file it copies" "MISS: bin/apart.js ran gh api" "$out"

# 6. Nothing recorded is said, never read as a pass with something checked.
out="$(python3 "$CHECK" "$FIX" "$WORK/none.rec" 2>&1)"; rc=$?
check_eq "no record exits 0" 0 "$rc"
check "and says nothing was checked" "no gh call was recorded, so nothing was checked" "$out"

# 7. run-all-tests.sh records the suites that name gh and fails the run on a miss. The repository
#    carries the check, as this one does; a suite that never names gh is never armed.
FX="$WORK/fx"
mkdir -p "$FX/tools" "$FX/payload/hooks/lib" "$FX/bin" "$FX/suites" "$WORK/fx-home/cfg" "$WORK/fx-home/spool"
cp "$CHECK" "$ROOT/tools/gh-bulk-scan.py" "$FX/tools/"
cp "$ROOT/payload/hooks/lib/shell_code_lines.py" "$ROOT/payload/hooks/lib/shell-words.py" "$FX/payload/hooks/lib/"
cp "$FIX/bin/seen.sh" "$FIX/bin/apart.js" "$FX/bin/"
cat > "$FX/suites/test-uses-gh.sh" <<'SH'
#!/usr/bin/env bash
R="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
W="$(mktemp -d)"; mkdir -p "$W/bin"
printf '#!/usr/bin/env bash\necho stand-in\n' > "$W/bin/gh"; chmod +x "$W/bin/gh"
export PATH="$W/bin:$PATH"
bash "$R/bin/seen.sh" > /dev/null
if [ -f "$R/run-apart" ]; then READER_PROGRAM=gh node "$R/bin/apart.js" > /dev/null; fi
rm -rf "$W"
printf 'SUITE-RESULT passed=1 failed=0\n'
SH
cat > "$FX/suites/test-quiet.sh" <<'SH'
#!/usr/bin/env bash
R="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
printf '%s\n' "${BASH_ENV:-none}" > "$R/quiet-env"
printf 'SUITE-RESULT passed=1 failed=0\n'
SH
git -C "$FX" init -q
git -C "$FX" add -A
: > "$FX/run-apart"
run_fx(){
  env -u GH_CALL_RECORD -u GH_CALL_RECORD_ROOT -u BASH_ENV \
    CLAUDE_HOME="$WORK/fx-home/cfg" SYNC_CLONE_REGISTRY="$WORK/fx-home/registry" SYNC_ZSHRC="$WORK/fx-home/zshrc" \
    SYNC_WATCH_PID_FILE="$WORK/fx-home/watch.pid" SYNC_HOLD_FILE="$WORK/fx-home/hold" CLAUDE_ISSUE_SPOOL_DIR="$WORK/fx-home/spool" \
    HOOK_TESTS_ROOT="$FX" HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKE_RECHECK=0 HOOK_TESTS_BUDGET=4 \
    bash "$ROOT/payload/hooks/run-all-tests.sh" "$FX/suites" 2>&1
}
out="$(run_fx)"; rc=$?
check "the runner names a suite's call the scan cannot see" "MISS: bin/apart.js ran gh api" "$out"
check "and fails the run on it" "gh-call-check" "$(printf '%s\n' "$out" | grep 'SUITES FAILED')"
check_eq "with a failing exit" 1 "$rc"
check_eq "a suite that never names gh runs without the recorder" "none" "$(cat "$FX/quiet-env" 2> /dev/null)"
rm -f "$FX/run-apart"
out="$(run_fx)"; rc=$?
check "with every call listed the run says what it checked" "gh-call-check: 1 gh calls recorded: 1 listed by the scan, 0 misses" "$out"
check_eq "and passes" 0 "$rc"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
