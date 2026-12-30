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
ok() { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "FAIL: $1"; }
same() { if [ "$1" = "$2" ]; then ok; else bad "$3: expected [$2], got [$1]"; fi; }

code_of() {
  python3 -c 'import sys
print("export const %sShape = () => 0; // %s_CODE" % (sys.argv[1], sys.argv[1].upper()))
for i in range(int(sys.argv[2]) * 1024 // 32):
    print("rows.push([%05d, \"padding\"]);;;" % i)' "$1" "$2"
}
cases_of() {
  python3 -c 'import sys
print(sys.argv[3])
for i in range(int(sys.argv[2]) * 1024 // 40):
    print("check(\"%s %05d\", () => pad());;;;" % (sys.argv[1], i))' "$1" "$2" "${3:-// nothing of this push}"
}
seed_parts() {
  local w="$1" late_kb="$2" pre="$3"
  (
    cd "$w" || exit 1
    mkdir -p lib tests
    [ "$late_kb" -lt 20 ] || code_of early 30 > lib/early.js
    code_of late "$late_kb" > lib/late.js
    printf 'export function main() { return 1; }\n' > lib/run.js
    cases_of plain 6 > tests/ab-plain.test.js
    cases_of words 2 '// run the main index, then run main again' > tests/ac-words.test.js
    cases_of bulk "$(( late_kb < 20 ? 50 : 20 ))" > tests/ad-bulk.test.js
    cases_of shape 1 'check(lateShape());' > "tests/${pre}m-shape.test.js"
    cases_of file 1 'load("../lib/late.js");' > "tests/${pre}z-file.test.js"
    cases_of own 1 > tests/run.test.js
    git add lib tests
    git commit -qm "a change with its tests"
  ) >/dev/null 2>&1
}
new_log() { JUDGE_LOG="$TMPROOT/log.$1"; rm -rf "$JUDGE_LOG"; mkdir -p "$JUDGE_LOG"; }
first_reading_of() {
  local f
  for f in "$JUDGE_LOG"/call.*; do
    [ -f "$f" ] && grep -q "$1" "$f" && grep -q '^TEST FILE CHANGES (' "$f" && { printf '%s' "$f"; return 0; }
  done
  printf '/dev/null'
}
tests_text() { awk '/^THE REST OF THE DIFF \(/ { exit } on { print } /^TEST FILE CHANGES \(/ { on = 1 }' "$1"; }
tests_in() { tests_text "$1" | sed -n 's|^diff --git a/tests/.* b/tests/\(.*\)\.test\.js$|\1|p' | paste -sd ' ' -; }
unread_beside() {
  python3 -c 'import glob, re, sys
seen = set()
for path in glob.glob(sys.argv[1] + "/call.*"):
    text = open(path).read()
    if sys.argv[2] in text:
        seen |= set(re.findall(r"check\(\"(\w+ \d+)\"", text))
want = set()
for path in glob.glob(sys.argv[3] + "/tests/*"):
    want |= set(re.findall(r"check\(\"(\w+ \d+)\"", open(path).read()))
print("%d of %d" % (len(want - seen), len(want)) if want - seen or not want else "none")' "$JUDGE_LOG" "$1" "$2"
}
judge_push() {
  STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$1" "git push" ${2:+"$2"}
}
section_of() {
  local path="$1"; shift
  printf 'diff --git a/%s b/%s\n--- a/%s\n+++ b/%s\n@@ -1 +1,2 @@\n' "$path" "$path" "$path" "$path"
  printf '+%s\n' "$@"
}
ordered() {
  python3 "$DIR/lib/tests-in-order.py" "$1" OWN EARLIER 2>&1 | sed -n 's/^+T: //p' | paste -sd ' ' -
}
new_unit() { UNIT="$(mktemp -d "$TMPROOT/unit.XXXXXX")"; : > "$UNIT/files"; : > "$UNIT/code"; : > "$UNIT/own"; : > "$UNIT/earlier"; }
LATE_BLOCK='{"result":"{\"verdict\":\"block\",\"changes\":[],\"missing\":[\"the late change\"]}"}'
late_untested() { printf '%s\t%s\nLATE_CODE\t%s\n' "$LATER_CALL" "$COVERED_NONE" "$LATE_BLOCK" > "$RULES"; }

new_log parts; : > "$RULES"
W="$(mk_repo)"; seed_parts "$W" 30 z
judge_push "$W"
want_code 0 "#5817 a large push every reading passes is allowed"
same "$(calls_in "$JUDGE_LOG")" 2 "#5817 (control) the push is read in two parts of code"
same "$(tests_in "$(first_reading_of LATE_CODE)")" "run zm-shape zz-file ab-plain ac-words ad-bulk" \
  "#5817 a part is first shown the tests that name its files or functions, then the rest in path order"
same "$(tests_in "$(first_reading_of EARLY_CODE)")" "ab-plain ac-words ad-bulk" \
  "#5817 a part no test names is shown them in path order"

new_log whole; : > "$RULES"
W="$(mk_repo)"; seed_parts "$W" 8 z
judge_push "$W"
same "$(calls_in "$JUDGE_LOG")" 1 "#5817 (control) code of 8 KB is read as one part"
same "$(tests_in "$(first_reading_of LATE_CODE)")" "run zm-shape zz-file ab-plain ac-words ad-bulk" \
  "#5817 code read whole beside tests too large for one reading is first shown the tests that name it"

new_log span; : > "$RULES"
W="$(mk_repo)"
(
  cd "$W" || exit 1
  mkdir -p lib tests
  { code_of head 50; code_of tail 10; } > lib/span.js
  cases_of plain 6 > tests/ab-plain.test.js
  cases_of bulk 20 > tests/ad-bulk.test.js
  cases_of head 1 'check(headShape());' > tests/zy-head.test.js
  cases_of tail 1 'check(tailShape());' > tests/zz-tail.test.js
  git add lib tests && git commit -qm "one large file with its tests"
) >/dev/null 2>&1
judge_push "$W"
same "$(calls_in "$JUDGE_LOG")" 2 "#5817 (control) one file is read in two parts"
same "$(tests_in "$(first_reading_of HEAD_CODE)")" "zy-head ab-plain ad-bulk" "#5817 the part that starts a file is first shown the test of a function it holds"
same "$(tests_in "$(first_reading_of TAIL_CODE)")" "zz-tail ab-plain ad-bulk" "#5817 the part that continues a file is first shown the test of a function it holds"

new_unit; echo lib/span.js > "$UNIT/files"
printf 'diff --git a/lib/span.js b/lib/span.js\n(this file continues from the reading before)\n function cutInside() {\n   one();\n+  two();\n }\n' > "$UNIT/code"
{ section_of tests/aa.test.js "T: aa"; section_of tests/zz.test.js "T: zz" "cutInside();"; } > "$UNIT/own"
same "$(ordered "$UNIT")" "zz aa" "#5817 a change after a cut belongs to the function the part's opening shows"

new_unit; echo lib/late.js > "$UNIT/files"
{
  section_of tests/mm.test.js "T: mm-committed"; section_of tests/nn.test.js "T: nn"
  section_of tests/mm.test.js "T: mm-pending" 'load("late.js")'
} > "$UNIT/own"
same "$(ordered "$UNIT")" "mm-committed mm-pending nn" "#5817 the two diffs of one test file move together, in their own order"

new_unit; printf 'bin/run\nMakefile\n' > "$UNIT/files"
{ section_of tests/aa.test.js "T: aa" "run it from the Makefile"; section_of tests/run.test.js "T: run"; section_of tests/test-Makefile.sh "T: make"; } > "$UNIT/own"
same "$(ordered "$UNIT")" "run make aa" "#5817 a file of one plain word and no ending counts only through the test named after it"

for pre in aa z; do
  new_log "untested.$pre"; late_untested
  W="$(mk_repo)"; seed_parts "$W" 30 "$pre"
  judge_push "$W"
  want_code 2 "#5817 one untested change among many tested ones is refused, the tests that name it sorting at $pre"
  want_stderr "have no test covering them" "#5817 as missing a test, the tests that name it sorting at $pre"
  want_stderr "the late change" "#5817 naming the change, the tests that name it sorting at $pre"
  same "$(unread_beside LATE_CODE "$W")" none "#5817 test changes not read beside the part refused for having no test, the tests that name it sorting at $pre"
done

new_log clock; late_untested
CLOCK="$TMPROOT/clock"; printf 'LATE_CODE\t200\n' > "$TMPROOT/clock-at"
W="$(mk_repo)"; seed_parts "$W" 30 z
REQUIRE_TESTS_CLOCK_FILE="$CLOCK" STUB_CLAUDE_CLOCK_AT="$TMPROOT/clock-at" judge_push "$W"
want_code 2 "#5817 running out of time before the rest of the tests is read is refused"
want_stderr "could not judge" "#5817 as could not judge"
want_stderr "ran out of time" "#5817 saying the time ran out"
want_stderr "tests/ad-bulk.test.js" "#5817 naming a test file left unread"
if grep -q 'tests/zz-file' <<< "$ERR"; then bad "#5817 the refusal says a test shown whole to the part's first reading was not shown"; else ok; fi

new_log fits; : > "$RULES"
W="$(mk_repo)"; seed_source_and_test "$W"
( cd "$W" && printf 'load("../lib/calc.js");\n' > tests/zz.test.js && printf 'pad();\n' > tests/aa.test.js && git add tests && git commit -qm "more tests" ) >/dev/null 2>&1
judge_push "$W"
same "$(tests_text "$JUDGE_LOG/call.1")" "$(git -C "$W" diff '@{u}' HEAD -- tests)" \
  "#5817 tests that fit one reading are sent as git gives them, in path order"

COUNTED="$TMPROOT/counted"; mkdir -p "$COUNTED"
STARTS="$TMPROOT/python-starts"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\nexec "%s" "$@"\n' "$STARTS" "$(PATH="$PATH_NOCLAUDE" command -v python3)" > "$COUNTED/python3"
chmod +x "$COUNTED/python3"
starts_for_order() { grep -Ec 'names\.add\(section_name|tests-in-order\.py' "$STARTS"; }
new_log count-fits; : > "$STARTS"
W="$(mk_repo)"; seed_source_and_test "$W"
judge_push "$W" "$COUNTED:$PATH_STUB"
same "$(starts_for_order)" 0 "#5817 programs started to order or cut tests that fit one reading"
if [ -s "$STARTS" ]; then ok; else bad "#5817 (control) no program start was counted at all, so the count of none proves nothing"; fi
new_log count-fits-parts; : > "$STARTS"
W="$(mk_repo)"
( cd "$W" && mkdir -p lib tests && code_of early 30 > lib/early.js && code_of late 30 > lib/late.js && cases_of file 1 'load("../lib/late.js");' > tests/zz-file.test.js && git add lib tests && git commit -qm "two files and a small test" ) >/dev/null 2>&1
judge_push "$W" "$COUNTED:$PATH_STUB"
same "$(calls_in "$JUDGE_LOG")" 2 "#5817 (control) the push with a small test is read in two parts"
same "$(starts_for_order)" 0 "#5817 programs started to order or cut tests that fit beside every part"
new_log count-cut; : > "$STARTS"
W="$(mk_repo)"; seed_parts "$W" 8 z
judge_push "$W" "$COUNTED:$PATH_STUB"
if [ "$(starts_for_order)" -ge 2 ]; then ok; else bad "#5817 (control) tests that do not fit started $(starts_for_order) programs to order and cut them, so the count cannot see them"; fi
case "$(ledger_last 14)" in *"in path order"*) bad "#5817 the record says the ordering failed where it worked: [$(ledger_last 14)]" ;; *) ok ;; esac

BROKEN="$TMPROOT/broken-hooks"; mkdir -p "$BROKEN"
cp "$HOOK" "$BROKEN/"; cp -RL "$DIR/lib" "$BROKEN/lib"
ORDERER="$BROKEN/lib/tests-in-order.py"
for how in missing fails short; do
  case "$how" in
    missing) rm -f "$ORDERER"; why="No such file" ;;
    fails) printf 'import sys\nprint("x" * 100000)\nsys.exit("the ordering broke")\n' > "$ORDERER"; why="the ordering broke" ;;
    short) printf 'print("diff --git a/tests/zz-file.test.js b/tests/zz-file.test.js")\n' > "$ORDERER"; why="gave back [0-9]+ of [0-9]+ bytes" ;;
  esac
  for late_kb in 8 30; do
    new_log "passed.$how.$late_kb"; : > "$RULES"
    W="$(mk_repo)"; seed_parts "$W" "$late_kb" z
    HOOK="$BROKEN/require-tests-before-push.sh" judge_push "$W"
    want_code 0 "#5817 ($how, $late_kb KB) a push every reading passes is allowed with the ordering broken"
    if grep -Eq "in path order.*$why" <<< "$(ledger_last 14)"; then ok; else bad "#5817 ($how, $late_kb KB) the record of a pass does not say the ordering failed and why: [$(ledger_last 14)]"; fi
    new_log "refused.$how.$late_kb"; late_untested
    HOOK="$BROKEN/require-tests-before-push.sh" judge_push "$W"
    want_code 2 "#5817 ($how, $late_kb KB) an untested change is refused with the ordering broken"
    want_stderr "in path order" "#5817 ($how, $late_kb KB) the refusal says the tests were shown in path order"
    want_stderr "$why" "#5817 ($how, $late_kb KB) the refusal says why"
    if grep -Eq "in path order.*$why" <<< "$(ledger_last 14)"; then ok; else bad "#5817 ($how, $late_kb KB) the record of a refusal does not say the ordering failed and why: [$(ledger_last 14)]"; fi
  done
  new_log "broken.$how"; late_untested
  W="$(mk_repo)"; seed_parts "$W" 30 z
  HOOK="$BROKEN/require-tests-before-push.sh" judge_push "$W"
  want_code 2 "#5817 ($how) an untested change is refused with the ordering broken"
  same "$(tests_in "$(first_reading_of LATE_CODE)")" "ab-plain ac-words ad-bulk" "#5817 ($how) the tests are shown in path order with the ordering broken"
  same "$(unread_beside LATE_CODE "$W")" none "#5817 ($how) test changes not read beside the part with the ordering broken"
done

new_log earlier; : > "$RULES"
W="$(mk_repo)"
(
  cd "$W" || exit 1
  git remote set-head origin "$(git symbolic-ref --short HEAD)"
  git checkout -qb feat
  mkdir -p tests
  cases_of old 1 'load("../lib/late.js");' > tests/zy-earlier.test.js
  cases_of stale 1 > tests/zx-earlier.test.js
  git add tests && git commit -qm "tests first" && git push -qu origin feat
) >/dev/null 2>&1
seed_parts "$W" 30 z
judge_push "$W"
R="$(first_reading_of LATE_CODE)"
same "$(tests_text "$R" | sed -n -e 's/^TESTS ALREADY ON THIS BRANCH.*/EARLIER/p' -e 's/^MORE TESTS CARRIED BY THIS PUSH.*/OWN/p' -e 's|^diff --git .*/\(.*\)\.test\.js$|\1|p' | paste -sd ' ' -)" \
  "run zm-shape zz-file EARLIER zy-earlier OWN ab-plain ac-words ad-bulk" \
  "#5817 a test pushed earlier that names the part's file comes before the push's own tests that do not, each run under the heading that says which push carried it"

require_tests_suite_result
