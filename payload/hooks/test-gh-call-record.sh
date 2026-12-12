#!/usr/bin/env bash
# payload/hooks/lib/gh-call-record.sh records every gh a suite's code runs with the file that
# started it, and tools/gh-call-check.py holds those calls against what tools/gh-bulk-scan.py
# --callers sees, naming each call it does not list as a miss (claude-config#4946). Here both run on
# a throwaway repository whose code runs a stand-in gh: a planted call in each shape the scan was
# blind to is listed, and a call the scan cannot see is named as a miss, seen to fail before the
# repository without it is seen to pass (L1). Nothing here runs the real gh.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(bash "$HERE/lib/checkout-root.sh" "$HERE/.." 2>/dev/null || true)"
RECORDER="$HERE/lib/gh-call-record.sh"
CHECK="${ROOT:+$ROOT/tools/gh-call-check.py}"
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
# gh run by a function the file sources, and gh handed to a function that runs its arguments.
mkdir -p "$FIX/lib"
cat > "$FIX/lib/reader.sh" <<'SH'
read_pr() { gh pr view "$1"; }
held_run() { # <seconds> <command...>
  local s="$1"; shift
  "$@"
}
SH
cat > "$FIX/bin/sourcing.sh" <<'SH'
#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/../lib/reader.sh"
read_pr 1
held_run 5 gh api repos/a/b/issues/1
SH
chmod +x "$FIX/bin/seen.sh" "$FIX/bin/mixed.sh" "$FIX/tests/test-own.sh" "$FIX/bin/sourcing.sh"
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
out="$(env -u GH_CALL_RECORD BASH_ENV="$RECORDER" GH_CALL_RECORD_ROOT="$FIX" PATH="$WORK/bin:$PATH" bash "$FIX/bin/seen.sh")"
check "with no record file named it still runs" "stand-in: issue comment" "$out"
check_eq "and writes nowhere" 3 "$(wc -l < "$REC" | tr -d ' ')"
# What every bash a recorded suite starts runs while reading the recorder forks nothing: a child a
# command substitution forks can end while that bash then waits in an open, which bash 3.2 fails
# rather than restarts, and a gate's reader went on without waiting (claude-config#5000). The
# branch read is the one from `elif [ -n "${GH_CALL_RECORD:-}" ]` to its `else`, comments left out.
forks="$(awk '/^elif \[ -n "\$\{GH_CALL_RECORD:-\}" \]/ { on = 1; next } on && /^else/ { exit } on && !/^[[:space:]]*#/' "$RECORDER" | grep -n -E '\$\(|`')"
check_eq "#5000 reading the recorder as BASH_ENV runs no command substitution" "" "$forks"
check_eq "#5000 and that branch was found to be read" "1" "$(grep -c -E '^elif \[ -n "\$\{GH_CALL_RECORD:-\}" \]' "$RECORDER")"

# 2. Each call is recorded with the file that started it.
: > "$REC"
rec bash "$FIX/bin/seen.sh" > /dev/null
rec node "$FIX/bin/variable.js" > /dev/null
rec node "$FIX/bin/later.js" > /dev/null
rec node --experimental-strip-types --no-warnings "$FIX/mods/typed.ts" > /dev/null
rec bash "$FIX/tests/test-own.sh" > /dev/null
rec bash "$FIX/bin/sourcing.sh" > /dev/null
check_eq "one record a call" 7 "$(wc -l < "$REC" | tr -d ' ')"
recorded="$(tr '\036\037' '><' < "$REC")"
check "naming the node file that ran gh" "node $FIX/bin/variable.js" "$recorded"
check "behind env, the program that ran gh in its place" "node $FIX/bin/later.js" "$recorded"
check "with its words" "<pr<view<1" "$recorded"
# A suite's own fake ps, or a PATH without ps, does not lose the file.
mkdir -p "$WORK/fakeps"
printf '#!/usr/bin/env bash\nexit 0\n' > "$WORK/fakeps/ps"; chmod +x "$WORK/fakeps/ps"
: > "$WORK/ps.rec"
PATH="$WORK/fakeps:$PATH" GH_CALL_RECORD="$WORK/ps.rec" BASH_ENV="$RECORDER" GH_CALL_RECORD_ROOT="$FIX" bash -c 'PATH="$1:$PATH" bash "$2"' _ "$WORK/bin" "$FIX/bin/seen.sh" > /dev/null
check "a fake ps on the PATH does not hide the file" "$FIX/bin/seen.sh" "$(cat "$WORK/ps.rec")"
: > "$WORK/ps.rec"
mkdir -p "$WORK/onlybash"; ln -s "$BASH" "$WORK/onlybash/bash"
GH_CALL_RECORD="$WORK/ps.rec" BASH_ENV="$RECORDER" GH_CALL_RECORD_ROOT="$FIX" PATH="$WORK/bin:$WORK/onlybash" "$BASH" "$FIX/bin/seen.sh" > /dev/null
check "nor a PATH with no ps on it" "$FIX/bin/seen.sh" "$(cat "$WORK/ps.rec")"

# 2b. A stand-in reached through a setting under another name records too, and a fake in another
#     language records by running the recorder's --record-for, as the repository's fakes do.
mkdir -p "$WORK/named"
printf '#!/usr/bin/env bash\necho "stand-in: $*"\n' > "$WORK/named/fake-gh"
printf '#!/usr/bin/env bash\necho "stand-in: $*"\n' > "$WORK/named/gh-run"
printf '#!/usr/bin/env bash\necho "helper: $*"\n' > "$WORK/named/gh-helper.sh"
cat > "$WORK/named/fake.js" <<'JS'
#!/usr/bin/env node
const { spawnSync } = require('child_process')
const recorder = process.env.BASH_ENV || ''
if (process.env.GH_CALL_RECORD && !process.env.GH_CALL_RECORD_SEEN && recorder.endsWith('/gh-call-record.sh')) {
  spawnSync('bash', [recorder, '--record-for', __filename, String(process.ppid), '--'].concat(process.argv.slice(2)), { stdio: 'ignore' })
}
console.log('fake: ' + process.argv.slice(2).join(' '))
JS
chmod +x "$WORK/named/fake-gh" "$WORK/named/gh-run" "$WORK/named/gh-helper.sh" "$WORK/named/fake.js"
NREC="$WORK/named.rec"
: > "$NREC"
nrec(){ BASH_ENV="$RECORDER" GH_CALL_RECORD="$NREC" GH_CALL_RECORD_ROOT="$FIX" READER_PROGRAM="$1" node "$FIX/bin/apart.js"; }
out="$(nrec "$WORK/named/fake-gh")"
check "a stand-in named fake-gh still answers" "stand-in: api repos/a/b/pulls" "$out"
nrec "$WORK/named/gh-run" > /dev/null
BASH_ENV="$RECORDER" GH_CALL_RECORD="$NREC" GH_CALL_RECORD_ROOT="$FIX" bash "$WORK/named/gh-helper.sh" > /dev/null
out="$(nrec "$WORK/named/fake.js")"
check "a fake in node still answers" "fake: api repos/a/b/pulls" "$out"
check_eq "stand-ins named fake-gh and gh-run record, a helper named gh-helper.sh does not, a node fake does" 3 "$(wc -l < "$NREC" | tr -d ' ')"
recorded="$(tr '\036\037' '><' < "$NREC")"
check "the node fake's record names it" "$WORK/named/fake.js	" "$recorded"
check "with its words" "<api<repos/a/b/pulls" "$recorded"
check "and the file that ran it, not the fake" "	>node $FIX/bin/apart.js" "$recorded"
: > "$NREC"
mkdir -p "$WORK/named/wrap"
printf '#!/usr/bin/env bash\nexec "%s" "$@"\n' "$WORK/named/fake.js" > "$WORK/named/wrap/gh"; chmod +x "$WORK/named/wrap/gh"
out="$(BASH_ENV="$RECORDER" GH_CALL_RECORD="$NREC" GH_CALL_RECORD_ROOT="$FIX" PATH="$WORK/named/wrap:$PATH" bash "$FIX/bin/seen.sh")"
check "a node fake behind a bash gh answers" "fake: issue comment 1" "$out"
check_eq "and is recorded once, by the gh in front of it" 1 "$(wc -l < "$NREC" | tr -d ' ')"
# A fake stops when its record cannot be written, which it learns only from the exit of
# --record-for: a record path that is a folder cannot be appended to.
mkdir -p "$WORK/unwritable.rec"
rc=0; GH_CALL_RECORD="$WORK/unwritable.rec" bash "$RECORDER" --record-for "$WORK/named/fake.js" "$$" -- api x 2>/dev/null || rc=$?
check_eq "--record-for exits non-zero when it cannot write the record" 70 "$rc"
rc=0; GH_CALL_RECORD="$WORK/named-ok.rec" bash "$RECORDER" --record-for "$WORK/named/fake.js" "$$" -- api x 2>/dev/null || rc=$?
check_eq "and 0 when it wrote it" "0 1" "$rc $(wc -l < "$WORK/named-ok.rec" | tr -d ' ')"

# 8. lib/gh-call-record-run.sh, the runner's half: a check that cannot run or crashes fails the run
#    in words of its own, never read as a check that found nothing or one that found misses.
mkdir -p "$WORK/broken" "$WORK/norecords"
printf 'x\tgh\t\t\n' > "$WORK/broken/1.ghrec"
ghr(){ ( . "$HERE/lib/gh-call-record-run.sh"; GHR_CHECK="$WORK/broken/check.py" GHR_ROOT="$WORK"; ghr_check "$1" ); }
printf 'raise SystemExit(2)\n' > "$WORK/broken/check.py"
out="$(ghr "$WORK/broken")"; rc=$?
check_eq "a check that cannot run fails" 1 "$rc"
check "and says so" "GH CALL CHECK COULD NOT RUN (exit 2)" "$out"
printf 'raise SystemExit(3)\n' > "$WORK/broken/check.py"
out="$(ghr "$WORK/broken")"; rc=$?
check_eq "a check that crashed fails" 1 "$rc"
check "and says it crashed" "GH CALL CHECK CRASHED (exit 3)" "$out"
check_not "with no word of misses" "Each MISS" "$out"
printf 'raise RuntimeError("boom")\n' > "$WORK/broken/check.py"
out="$(ghr "$WORK/broken")"; rc=$?
check_eq "a check dying before it could catch its own error fails" 1 "$rc"
check "and says it crashed, not that it found misses" "GH CALL CHECK CRASHED (exit 1, naming no MISS)" "$out"
check_not "with no word of misses" "Each MISS" "$out"
printf 'print("MISS: bin/a.sh ran gh api (1 calls)")\nraise SystemExit(1)\n' > "$WORK/broken/check.py"
out="$(ghr "$WORK/broken")"; rc=$?
check_eq "a check that found a miss fails" 1 "$rc"
check "and says what a miss is" "Each MISS is a gh call a suite made" "$out"
out="$(ghr "$WORK/norecords")"; rc=$?
check_eq "with no record file it is quiet and passes" "0:" "$rc:$out"

# The checker and the scan live in the repository; an installed copy of the hooks has neither.
if [ -z "$ROOT" ] || [ ! -f "$CHECK" ]; then
  echo "SUITE-PART-UNMEASURED the repository's own fakes (2c), the check of recorded calls against the scan (3 to 6b), the runner's recording (7) and the unrecorded fakes scan (7b), because $HERE/.. is not the payload of a claude-config checkout, so tools/gh-call-check.py is not here"
  echo
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  [ "$fail" -eq 0 ]
  exit
fi

# 2c. The repository's own fakes in other languages record as the bash stand-ins do.
for fake in payload/skills/pennie-dev-update/tests/fake-gh.js payload/skills/next-issue/tests/fake-gh.py payload/skills/design-rounds/score/tests/fake_gh.py; do
  : > "$NREC"
  case "$fake" in *.js) runner=node ;; *) runner=python3 ;; esac
  printf '#!/usr/bin/env bash\nexec %s "%s" "$@"\n' "$runner" "$ROOT/$fake" > "$WORK/named/run-fake"; chmod +x "$WORK/named/run-fake"
  READER_PROGRAM="$WORK/named/run-fake" BASH_ENV="$RECORDER" GH_CALL_RECORD="$NREC" GH_CALL_RECORD_ROOT="$FIX" \
    node "$FIX/bin/apart.js" > /dev/null 2>&1 < /dev/null
  recorded="$(tr '\036\037' '><' < "$NREC")"
  check_eq "$fake records one call" 1 "$(wc -l < "$NREC" | tr -d ' ')"
  check "naming itself and the file that ran it" "$ROOT/$fake	<api<repos/a/b/pulls	>" "$recorded"
  check "and the file that ran it" ">node $FIX/bin/apart.js" "$recorded"
done

# 3. The check: every call listed passes, and the three shapes are each listed, as are a call made
#    in a function the file sources and gh handed to a function that runs its arguments.
out="$(python3 "$CHECK" "$FIX" "$REC" 2>&1)"; rc=$?
check_eq "calls the scan lists pass" 0 "$rc"
check "and are counted" "7 gh calls recorded: 6 listed by the scan, 0 misses, 1 made by test code" "$out"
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

# 4b. Code run inline (bash -c) is held against the files it loads: a library function it sources
#     that the scan lists passes, one the scan does not see is a miss on that library, and a gh the
#     inline code runs itself belongs to the file that wrote it, here a test.
cat > "$FIX/lib/hidden.sh" <<'SH'
hidden_read() { "$READER_PROGRAM" api repos/a/b/pulls; }
SH
cat > "$FIX/tests/test-inline.sh" <<'SH'
#!/usr/bin/env bash
bash -c '. "$1/reader.sh" && read_pr 2' _ "$1/lib"
bash -c '. "$1/hidden.sh" && hidden_read' _ "$1/lib"
bash -c 'gh issue list --limit 5' _ "$1/lib"
SH
git -C "$FIX" add -A
REC="$WORK/inline.rec"
rec bash "$FIX/tests/test-inline.sh" "$FIX" > /dev/null
out="$(python3 "$CHECK" "$FIX" "$REC" 2>&1)"; rc=$?
check "inline code is held against what it loads" "3 gh calls recorded: 1 listed by the scan, 1 misses, 1 made by test code, 0 with no file found" "$out"
check "a library it loads that the scan does not see is the miss" "MISS: lib/hidden.sh ran gh api" "$out"
check "and a gh the inline code runs itself is the test's" "test code: tests/test-inline.sh ran gh 1 time" "$out"
REC="$WORK/calls.rec"

# 4c. Loads written the long way are followed: a source through $(cd "$(dirname ...)" && pwd), and
#     a require of path.join(__dirname, ...).
cat > "$FIX/bin/nested.sh" <<'SH'
#!/usr/bin/env bash
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../lib/reader.sh" || exit 1
read_pr 3
SH
cat > "$FIX/lib/gh.js" <<'JS'
const { spawnSync } = require('child_process')
module.exports = (n) => spawnSync('gh', ['api', `repos/a/b/issues/${n}`], { stdio: 'inherit' })
JS
cat > "$FIX/mods/joined.js" <<'JS'
const path = require('path')
require(path.join(__dirname, '..', 'lib', 'gh.js'))(4)
JS
git -C "$FIX" add -A
REC="$WORK/long.rec"
rec bash "$FIX/bin/nested.sh" > /dev/null
rec node "$FIX/mods/joined.js" > /dev/null
out="$(python3 "$CHECK" "$FIX" "$REC" 2>&1)"; rc=$?
check "both are followed to the file that runs gh" "2 gh calls recorded: 2 listed by the scan, 0 misses" "$out"
REC="$WORK/calls.rec"

# 5. Code run from a copy outside the repository is matched to the file it copies.
mkdir -p "$WORK/home/.claude/bin"
cp "$FIX/bin/apart.js" "$WORK/home/.claude/bin/apart.js"
: > "$REC"
rec node "$WORK/home/.claude/bin/apart.js" > /dev/null
out="$(python3 "$CHECK" "$FIX" "$REC" 2>&1)"; rc=$?
check "a copy's call is named by the file it copies" "MISS: bin/apart.js ran gh api" "$out"
# A copy alone in a folder of its own, as a suite stages one hook, matches by a name no other
# tracked file has; a name two tracked files share matches neither.
mkdir -p "$WORK/flat/18"
cp "$FIX/bin/apart.js" "$WORK/flat/18/apart.js"
cp "$FIX/bin/seen.sh" "$WORK/flat/18/seen.sh"
mkdir -p "$FIX/mods/again" && cp "$FIX/bin/seen.sh" "$FIX/mods/again/seen.sh" && git -C "$FIX" add -A
: > "$REC"
rec node "$WORK/flat/18/apart.js" > /dev/null
rec bash "$WORK/flat/18/seen.sh" > /dev/null
out="$(python3 "$CHECK" "$FIX" "$REC" 2>&1)"; rc=$?
check "a lone copy is named by the one tracked file of its name" "MISS: bin/apart.js ran gh api" "$out"
check "a copy whose name two files share is named by neither" "1 with no file found" "$out"
git -C "$FIX" rm -q -r --cached mods/again && rm -rf "$FIX/mods/again"

# 6. Nothing recorded is said, never read as a pass with something checked.
out="$(python3 "$CHECK" "$FIX" "$WORK/none.rec" 2>&1)"; rc=$?
check_eq "no record exits 0" 0 "$rc"
check "and says nothing was checked" "no gh call was recorded, so nothing was checked" "$out"

# 6b. A check that crashes exits 3 in words of its own, never 1, which means a miss was found.
mkdir -p "$WORK/nogit"
printf 'x\tgh\tapi\t\n' > "$WORK/nogit.rec"
out="$(python3 "$CHECK" "$WORK/nogit" "$WORK/nogit.rec" 2>&1)"; rc=$?
check_eq "a check that crashes (a root git cannot list) exits 3" 3 "$rc"
check "and says it crashed, naming the error" "gh-call-check: the check crashed, so no call was checked: CalledProcessError" "$out"
check_not "and names no miss" "MISS:" "$out"

# 7. run-all-tests.sh records the suites that name gh and fails the run on a miss. The repository
#    carries the check, as this one does; a suite that never names gh is never armed.
FX="$WORK/fx"
mkdir -p "$FX/tools" "$FX/payload/hooks/lib" "$FX/bin" "$FX/suites" "$WORK/fx-home/cfg" "$WORK/fx-home/spool"
cp "$CHECK" "$ROOT/tools/gh-bulk-scan.py" "$FX/tools/"
python3 "$HERE/lib/install-hook-libs.py" "$HERE/lib" "$FX/payload/hooks/lib" shell_code_lines.py shell-words.py > /dev/null \
  || check "the scan's helpers install into the runner's repository" "installed" "not installed"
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
    bash "$HERE/run-all-tests.sh" "$FX/suites" 2>&1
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


# 7b. A gh stand-in written for sh reads no BASH_ENV and is never recorded, so --unrecorded names
#     each one a suite writes, in every way a suite writes one, and the repository has none.
SI="$WORK/standins"
mkdir -p "$SI/tests"
# Written with @! for the shebang's #!, so this suite is not itself listed.
sed 's/@!/#!/' > "$SI/tests/test-writes.sh" <<'SH'
@!/usr/bin/env bash
printf '@!/bin/sh\nexit 1\n' > "$W/bin/gh"; chmod +x "$W/bin/gh"
cat > "$W/other/gh" <<EOF
@!/bin/sh
echo hi
EOF
printf '@!/bin/sh\ncase "$*" in *) printf %s ;; esac\n' \
  "'{}'" > "$W/third/gh"
printf '@!/bin/bash\nexit 1\n' > "$W/ok/gh"
cat > "$W/ok2/gh" <<'EOF'
@!/usr/bin/env bash
EOF
printf '@!/bin/sh\nexit 1\n' > "$W/bin/git"
SH
git -C "$SI" init -q
git -C "$SI" add -A
out="$(python3 "$CHECK" "$SI" --unrecorded 2>&1)"; rc=$?
check_eq "a stand-in written for sh fails the listing" 1 "$rc"
check "on the line that writes it" "UNRECORDED: tests/test-writes.sh:2" "$out"
check "after a heredoc opened into it" "UNRECORDED: tests/test-writes.sh:4" "$out"
check "with the target on the next line" "UNRECORDED: tests/test-writes.sh:7" "$out"
check_eq "and nothing else: bash stand-ins and other programs pass" 3 "$(printf '%s\n' "$out" | grep -c '^UNRECORDED')"
# Fakes in other languages, and stand-ins reached through a setting, written with @GH for _GH too.
sed 's/@!/#!/; s/@GH/_GH/' > "$SI/tests/fake-gh.js" <<'JS'
@!/usr/bin/env node
console.log('answers, records nothing')
JS
sed 's/@!/#!/' > "$SI/tests/fake_gh.py" <<'PY'
@!/usr/bin/env python3
import os, subprocess, sys
subprocess.run(["bash", os.environ.get("BASH_ENV", ""), "--record-for", __file__, str(os.getppid()), "--"] + sys.argv[1:])
PY
sed 's/@!/#!/' > "$SI/tests/stub-gh.sh" <<'SH'
@!/usr/bin/env bash
echo "a bash fake named with a dot is not matched by name"
SH
sed 's/@!/#!/; s/@GH/_GH/g' > "$SI/tests/test-more.sh" <<'SH'
@!/usr/bin/env bash
READER@GH="$W/reader" bash "$W/tool.sh"
OTHER@GH="$W/fake-gh" ALSO@GH="$W/no-such-gh" bash "$W/tool.sh"
MISSING@GH="$W/absent" bash "$W/tool.sh"
printf '@!/usr/bin/env bash\necho reader\n' > "$W/reader"; chmod +x "$W/reader"
SH
sed 's/@!/#!/' > "$SI/tests/writes.test.js" <<'JS'
fs.writeFileSync(path.join(BIN, 'gh'), '@!/bin/sh\nexit 97\n', { mode: 0o755 })
fs.writeFileSync(path.join(BIN, 'gh'), '@!/bin/bash\nexit 97\n', { mode: 0o755 })
fs.writeFileSync(path.join(POISON, 'gh'),
  '@!/bin/sh\necho poison\n', { mode: 0o755 })
JS
git -C "$SI" add -A
out="$(python3 "$CHECK" "$SI" --unrecorded 2>&1)"; rc=$?
check "a fake in node that does not run the recorder is named" "UNRECORDED: tests/fake-gh.js" "$out"
check_not "one that does is not" "tests/fake_gh.py" "$out"
check "a bash fake whose name has a dot is named" "UNRECORDED: tests/stub-gh.sh" "$out"
check "a stand-in reached through a setting under a name the recorder does not match is named" "UNRECORDED: tests/test-more.sh:2" "$out"
check_not "one under a name it matches is not" "tests/test-more.sh:3" "$out"
check_not "nor one pointed at a path the suite never writes, which runs nothing" "tests/test-more.sh:4" "$out"
check "a stand-in a JavaScript test writes for sh is named" "UNRECORDED: tests/writes.test.js:1" "$out"
check_not "and one it writes for bash is not" "tests/writes.test.js:2" "$out"
check "nor one whose text is on the next line" "UNRECORDED: tests/writes.test.js:3" "$out"
out="$(python3 "$CHECK" "$ROOT" --unrecorded 2>&1)"; rc=$?
check_eq "the repository writes no gh stand-in the recorder cannot see" "0:" "$rc:$out"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
