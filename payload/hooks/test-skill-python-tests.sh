#!/usr/bin/env bash
# send-gate: scans skills/ hooks/lib/skill-python-tests.py hooks/lib/skill-python-tests-pieces.py hooks/lib/skill-python-tests-pieces.tsv hooks/lib/skill-python-tests-harness.sh hooks/test-skill-python-tests-1.sh hooks/test-skill-python-tests-2.sh hooks/test-skill-python-tests-3.sh hooks/test-skill-python-tests-4.sh hooks/test-skill-python-tests-5.sh
# Proves the runner of every skill's Python tests can fail, and holds the list that deals the real
# skills' test files into pieces to the disk (claude-config#676, #5435).
#
# Skill tests used to need a `test-*.sh` wrapper each before run-all-tests.sh would find them, and a
# skill that forgot one shipped tests nothing ran: payload/skills/reel-plan/scripts/
# test_render_card.py held 28 tests and had no wrapper, so none of them ran anywhere. A behaviour
# every skill has to opt into is one the next skill forgets (L621), so there is one runner,
# hooks/lib/skill-python-tests.py. The real skills' test files run in the pieces
# test-skill-python-tests-<piece>.sh, which lib/skill-python-tests-pieces.tsv deals them to, and this
# suite fails when a test file on disk is in no piece or in two, so a test file added to any skill
# is refused here until it is dealt to one, and no file is run twice.
#
# The runner is checked against fixtures first, each built so a broken runner would pass it
# (L1, L98): a failing test, a module that cannot import, a folder with no tests, a test file with no
# tests in it, a test that asks for an argument it cannot be given, and a file whose process ends
# without reporting. Then the pieces list and the harness are checked against fixtures, and last the
# real list against the real skills.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
# Arming and the runner turn bytecode off for every suite (#2751). This one checks that the skill
# test runner writes none of its own, so it runs it with that cleared.
unset PYTHONDONTWRITEBYTECODE PYTHONPYCACHEPREFIX

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUNNER="$DIR/lib/skill-python-tests.py"
ROOT="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
SKILLS="$ROOT/payload/skills"
# The repository's skills, never an installed ~/.claude/skills: that folder also holds skills no send
# carries (the Claude app's own downloads, plugin skills), whose tests this suite has no say over
# (L36). An installed copy says so in the shape the runner reads as NOT RUN, and the runner re-runs
# it from the checkout (claude-config#155, #237).
if [ -z "$ROOT" ] || [ ! -d "$SKILLS" ]; then
  printf 'SUITE-NOT-RUN %s\n' "runs the repository's payload/skills tests, and $DIR is not in a claude-config checkout"
  exit 2
fi

pass=0
fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "FAIL: $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/    /' | awk 'NR <= 30'; return 0; }

if ! command -v python3 >/dev/null 2>&1; then
  echo "FAIL: python3 is not on PATH, so no skill's Python tests could be run. Refusing to report them as passing."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/skill-py-tests.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

run() { # run <dir>...: sets out and rc
  out="$(python3 "$RUNNER" "$@" 2>&1)"; rc=$?
}
result_of() { # the runner's own count line, never a scrape of unittest's summary (L107)
  printf '%s\n' "$out" | sed -n 's/^PY-TESTS-RESULT passed=\([0-9]*\) failed=\([0-9]*\)$/\1 \2/p' | tail -n 1
}

# --- a healthy skill: a unittest class and a bare function, each in a different file ------------
mkdir -p "$TMP/good/tests" "$TMP/good/scripts"
cat > "$TMP/good/tests/test_unit.py" <<'PY'
import unittest
class T(unittest.TestCase):
    def test_adds(self):
        self.assertEqual(1 + 1, 2)
PY
cat > "$TMP/good/scripts/test_bare.py" <<'PY'
def testdata():
    return ["a", "b"]


def test_plain_assert():
    assert "a" in testdata()
PY
run "$TMP/good"
[ "$rc" -eq 0 ] && [ "$(result_of)" = "2 0" ] && ok \
  || bad "a unittest class and a bare test function both run and pass (rc=$rc, result=$(result_of))" "$out"

# --- a failing bare function fails the run and names itself --------------------------------------
mkdir -p "$TMP/red"
cat > "$TMP/red/test_red.py" <<'PY'
def test_this_one_is_wrong():
    assert 1 == 2, "one is not two"
def test_this_one_is_right():
    assert True
PY
run "$TMP/red"
[ "$rc" -eq 1 ] && [ "$(result_of)" = "1 1" ] && grep -q 'test_this_one_is_wrong' <<< "$out" && ok \
  || bad "a failing test fails the run, is counted, and is named (rc=$rc, result=$(result_of))" "$out"

# --- counts are test methods, so subTests can never drive the pass count below zero (#1855) -------
# Each failing subTest adds its own failure or error while testsRun counts its method once, and the
# runner once subtracted the first from the second: a file whose subTests all errored printed
# passed=-12 failed=37. Two methods whose every case fails or errors are two failed methods.
mkdir -p "$TMP/subfail"
cat > "$TMP/subfail/test_subfail.py" <<'PY'
import unittest
class T(unittest.TestCase):
    def test_every_case_errors(self):
        for n in range(5):
            with self.subTest(n=n):
                raise AttributeError("the module under test is empty")
    def test_every_case_fails(self):
        for n in range(4):
            with self.subTest(n=n):
                self.assertEqual(n, -1)
PY
run "$TMP/subfail"
[ "$rc" -eq 1 ] && [ "$(result_of)" = "0 2" ] && grep -q 'test_subfail.py passed=0 failed=2$' <<< "$out" && ok \
  || bad "a file whose subTests all fail or error counts two failed methods and passed=0, never negative (rc=$rc, result=$(result_of))" "$out"

# A method passes only if none of its subTests failed or errored; one skipped as a whole is neither
# passed nor failed, while one whose cases skip but which itself ran to the end counts as passed.
mkdir -p "$TMP/submixed"
cat > "$TMP/submixed/test_submixed.py" <<'PY'
import unittest
class T(unittest.TestCase):
    def test_some_cases_fail(self):
        for n in range(4):
            with self.subTest(n=n):
                self.assertLess(n, 2)
    def test_all_cases_pass(self):
        for n in range(3):
            with self.subTest(n=n):
                self.assertGreaterEqual(n, 0)
    def test_plain_no_subtest(self):
        self.assertTrue(True)
    def test_whole_method_skipped(self):
        self.skipTest("not on this machine")
    def test_cases_skipped(self):
        for n in range(3):
            with self.subTest(n=n):
                self.skipTest("each case skipped")
PY
run "$TMP/submixed"
[ "$rc" -eq 1 ] && [ "$(result_of)" = "3 1" ] && ok \
  || bad "a method with some failing subTests is one failure, and its passing neighbours still count (rc=$rc, result=$(result_of))" "$out"

# A class whose setUpClass fails runs none of its methods and is reported as one failure, beside a
# plain test in the same file that still passes, never as a file that holds no tests.
mkdir -p "$TMP/classfail"
cat > "$TMP/classfail/test_classfail.py" <<'PY'
import unittest
class T(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        raise RuntimeError("class setup broke")
    def test_never_runs(self):
        pass
def test_plain_passes():
    assert True
PY
run "$TMP/classfail"
[ "$rc" -eq 1 ] && [ "$(result_of)" = "1 1" ] && grep -q 'class setup broke' <<< "$out" && ok \
  || bad "a failing setUpClass is one failure and the passing plain test still counts (rc=$rc, result=$(result_of))" "$out"

mkdir -p "$TMP/classonly"
cat > "$TMP/classonly/test_classonly.py" <<'PY'
import unittest
class T(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        raise RuntimeError("class setup broke")
    def test_never_runs(self):
        pass
PY
run "$TMP/classonly"
[ "$rc" -eq 1 ] && [ "$(result_of)" = "0 1" ] && ! grep -q 'holds no tests' <<< "$out" && ok \
  || bad "a file whose only class fails setUpClass is one failure, not also a file with no tests (rc=$rc, result=$(result_of))" "$out"

# --- a module that cannot import is a failure, never a smaller run --------------------------------
mkdir -p "$TMP/noimport"
printf 'import a_module_that_does_not_exist_anywhere\ndef test_x():\n    pass\n' > "$TMP/noimport/test_broken.py"
run "$TMP/noimport"
[ "$rc" -eq 1 ] && grep -q 'test_broken.py' <<< "$out" && grep -q 'a_module_that_does_not_exist_anywhere' <<< "$out" && ok \
  || bad "a test file that cannot import fails the run and names the file and the cause (rc=$rc)" "$out"

# --- nothing to run is not a pass ---------------------------------------------------------------
mkdir -p "$TMP/empty/scripts"
printf 'print("not a test")\n' > "$TMP/empty/scripts/tool.py"
run "$TMP/empty"
[ "$rc" -ne 0 ] && grep -q 'found no test files' <<< "$out" && ok \
  || bad "a folder holding no test files is refused, not reported as passing (rc=$rc)" "$out"

# --- a test file that holds no tests is not a pass either ----------------------------------------
mkdir -p "$TMP/hollow"
printf 'HELPER = 1\n' > "$TMP/hollow/test_hollow.py"
run "$TMP/hollow"
[ "$rc" -eq 1 ] && grep -q 'test_hollow.py' <<< "$out" && grep -q 'holds no tests' <<< "$out" && ok \
  || bad "a test file with no tests in it fails, by name (rc=$rc)" "$out"

# --- a test asking for a fixture this runner cannot supply fails, never silently skips ------------
mkdir -p "$TMP/fixture"
printf 'def test_wants_tmp_path(tmp_path):\n    assert tmp_path\n' > "$TMP/fixture/test_fixture.py"
run "$TMP/fixture"
[ "$rc" -eq 1 ] && grep -q 'test_wants_tmp_path' <<< "$out" && grep -q 'tmp_path' <<< "$out" && ok \
  || bad "a test function that needs an argument fails and names it (rc=$rc)" "$out"

# --- a file whose process ends without reporting is a failure ------------------------------------
mkdir -p "$TMP/vanish"
printf 'import os\nos._exit(0)\n' > "$TMP/vanish/test_vanish.py"
run "$TMP/vanish"
[ "$rc" -eq 1 ] && grep -q 'test_vanish.py' <<< "$out" && grep -q 'ended without reporting' <<< "$out" && ok \
  || bad "a test file whose process exits without a result is a failure (rc=$rc)" "$out"

# --- two files that each import a sibling of the same name get their own ------------------------
mkdir -p "$TMP/twins/a" "$TMP/twins/b"
printf 'WHO = "a"\n' > "$TMP/twins/a/helper.py"
printf 'WHO = "b"\n' > "$TMP/twins/b/helper.py"
printf 'import helper\ndef test_mine():\n    assert helper.WHO == "a"\n' > "$TMP/twins/a/test_a.py"
printf 'import helper\ndef test_mine():\n    assert helper.WHO == "b"\n' > "$TMP/twins/b/test_b.py"
run "$TMP/twins"
[ "$rc" -eq 0 ] && [ "$(result_of)" = "2 0" ] && ok \
  || bad "each test file imports the helper beside it, not one cached by another file (rc=$rc, result=$(result_of))" "$out"

# --- a folder that is not there is refused by name ----------------------------------------------
run "$TMP/no-such-folder"
[ "$rc" -eq 2 ] && grep -q 'no-such-folder' <<< "$out" && ok \
  || bad "a folder that does not exist is refused by name, not treated as empty (rc=$rc)" "$out"

# --- a test file named by its path runs alone, which is how each piece runs its share -------------
run "$TMP/good/tests/test_unit.py"
[ "$rc" -eq 0 ] && [ "$(result_of)" = "1 0" ] && [ "$(grep -c '^FILE ' <<< "$out")" = "1" ] \
  && grep -q '^FILE .*/good/tests/test_unit.py passed=1 failed=0$' <<< "$out" && ok \
  || bad "a test file named by its path runs alone, not its whole folder (rc=$rc, result=$(result_of))" "$out"

run "$TMP/good/tests/test_unit.py" "$TMP/red/test_red.py"
[ "$rc" -eq 1 ] && [ "$(result_of)" = "2 1" ] && [ "$(grep -c '^FILE ' <<< "$out")" = "2" ] && ok \
  || bad "two test files named by path both run, and a failure in either fails the run (rc=$rc, result=$(result_of))" "$out"

run "$TMP/good/tests/test_no_such_file.py"
[ "$rc" -eq 2 ] && grep -q 'test_no_such_file.py' <<< "$out" && ok \
  || bad "a test file that does not exist is refused by name, never run as nothing (rc=$rc)" "$out"

run "$TMP/empty/scripts/tool.py"
[ "$rc" -eq 2 ] && grep -q 'tool.py' <<< "$out" && grep -q 'not a test file' <<< "$out" && ok \
  || bad "a file not shaped like a test is refused by name, never run as one (rc=$rc)" "$out"

# --- a timeout that is not a number is refused by name, never a traceback -----------------------
out="$(SKILL_PY_TESTS_TIMEOUT=soon python3 "$RUNNER" "$TMP/good" 2>&1)"; rc=$?
[ "$rc" -eq 2 ] && grep -q 'SKILL_PY_TESTS_TIMEOUT must be a number' <<< "$out" && ok \
  || bad "a timeout that is not a number is refused, naming the variable (rc=$rc)" "$out"

mkdir -p "$TMP/slow"
printf 'import time\ndef test_never_ends():\n    time.sleep(600)\n' > "$TMP/slow/test_slow.py"
FILE_LIMIT=600
mkdir -p "$TMP/early-stop"
cat > "$TMP/early-stop/sitecustomize.py" <<PY
import subprocess
run_for_real = subprocess.run
def run(command, **options):
    if str(command[-1]).endswith("/slow/test_slow.py") and options.get("timeout") == $FILE_LIMIT:
        options["timeout"] = 0.1
    return run_for_real(command, **options)
subprocess.run = run
PY
EARLY_STOP=(PYTHONPATH="$TMP/early-stop${PYTHONPATH:+:$PYTHONPATH}" PYTHONDONTWRITEBYTECODE=1 SKILL_PY_TESTS_TIMEOUT="$FILE_LIMIT")
run_at_load() {
  local load="$1" cores="$2"; shift 2
  out="$(env "${EARLY_STOP[@]}" LOAD_AVERAGE_CMD="$load" LOAD_AVERAGE_CORES="$cores" HOOK_TESTS_SLOTS=4 python3 "$RUNNER" "$@" 2>&1)"; rc=$?
}
run_at_load "echo 12.5" 12 "$TMP/slow/test_slow.py"
[ "$rc" -eq 3 ] && ! grep -q '^FAIL' <<< "$out" \
  && grep -q '^STOPPED, UNMEASURED: .*/slow/test_slow.py .* load average of 12.5 on 12 cores' <<< "$out" \
  && grep -q '^FILE .*/slow/test_slow.py passed=0 failed=0 unmeasured=1$' <<< "$out" \
  && grep -q '^PY-TESTS-RESULT passed=0 failed=0 unmeasured=1$' <<< "$out" && ok \
  || bad "#5378 a file ended at its limit at a load above the core count is stopped and unmeasured, naming the load and the cores, and never a pass or a failure (rc=$rc)" "$out"
run_at_load "echo 12" 12 "$TMP/slow/test_slow.py"
[ "$rc" -eq 1 ] && [ "$(result_of)" = "0 1" ] && ! grep -q 'UNMEASURED' <<< "$out" \
  && grep -q '^FAIL: .*/slow/test_slow.py was still running after '"$FILE_LIMIT"'s' <<< "$out" \
  && grep -q 'load average was 12 on 12 cores' <<< "$out" && ok \
  || bad "#5378 a file ended at its limit at a load equal to the core count is a failure, saying the load it was judged at (rc=$rc)" "$out"
run_at_load "false" 12 "$TMP/slow/test_slow.py"
[ "$rc" -eq 1 ] && [ "$(result_of)" = "0 1" ] && grep -q 'load average could not be read' <<< "$out" && ok \
  || bad "#5378 a file ended at its limit when the load cannot be read is a failure, saying so (rc=$rc)" "$out"
run_at_load "echo 90" none "$TMP/slow/test_slow.py"
[ "$rc" -eq 1 ] && [ "$(result_of)" = "0 1" ] && grep -q 'core count could not be read' <<< "$out" && ok \
  || bad "#5378 a file ended at its limit when the core count cannot be read is a failure, saying so (rc=$rc)" "$out"
mkdir -p "$TMP/alone"; ln -s "$RUNNER" "$TMP/alone/"
out="$(env "${EARLY_STOP[@]}" LOAD_AVERAGE_CMD="echo 90" LOAD_AVERAGE_CORES=12 python3 "$TMP/alone/${RUNNER##*/}" "$TMP/slow/test_slow.py" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && [ "$(result_of)" = "0 1" ] && grep -q 'alone/load-average.sh' <<< "$out" && ok \
  || bad "#5378 a file ended at its limit with no load reader beside the runner is a failure, naming the reader (rc=$rc)" "$out"
run_at_load "echo 90" 12 "$TMP/slow/test_slow.py" "$TMP/red/test_red.py"
[ "$rc" -eq 1 ] && grep -q '^STOPPED, UNMEASURED: ' <<< "$out" && grep -q '^PY-TESTS-RESULT passed=1 failed=1 unmeasured=1$' <<< "$out" && ok \
  || bad "#5378 a failure beside an unmeasured file still fails the run (rc=$rc)" "$out"

# --- the runner writes no bytecode into the skills it reads --------------------------------------
left="$(find "$TMP" \( -name '__pycache__' -o -name '*.pyc' \) -print)"
if [ -n "$left" ]; then
  bad "the runner left bytecode beside the tests it ran" "$left"
else
  ok
fi

# =================================================================================================
# THE PIECES (claude-config#5435). The real skills' test files run in pieces, each a suite of its
# own, test-skill-python-tests-<piece>.sh, dealt by each file's measured cost in one list,
# lib/skill-python-tests-pieces.tsv, and run through one harness, lib/skill-python-tests-harness.sh.
# Run as one suite they cost more than half the wall limit at a load near 100, which the cost
# ceiling refuses (L315). This suite holds that list to the disk: every test file in exactly one
# piece, every piece with a suite that runs it and sends for its skills and for any other skill whose
# folder its test files name, no suite for a piece the
# list does not name, and no piece whose recorded cost is over a third of the ceiling. The checks are
# seen to fail on fixtures first (L1), then run against the real list.
# =================================================================================================
PIECES_PY="$DIR/lib/skill-python-tests-pieces.py"
HARNESS="$DIR/lib/skill-python-tests-harness.sh"

listing() { # <skills folder>: every test file under it, relative to it, found without the runner's own discovery (L70)
  local f
  find "$1" \( -name '__pycache__' -o -name node_modules -o -name .git \) -prune -o -type f \( -name 'test_*.py' -o -name '*_test.py' \) -print \
    | while IFS= read -r f; do printf '%s\n' "${f#"$1"/}"; done | LC_ALL=C sort
}

P="$TMP/pieces"
mkdir -p "$P/skills/a" "$P/skills/b/tests" "$P/skills/c" "$P/hooks"
for f in a/test_a.py b/tests/test_b.py c/test_c.py; do printf 'def test_x():\n    pass\n' > "$P/skills/$f"; done
piece_suite() { # <piece> <scopes> [<piece it runs>]: a piece suite, written as the real ones are
  printf '#!/usr/bin/env bash\n# send-gate: scans %s hooks/lib/skill-python-tests.py\nskill_py_run_piece %s\n' "$2" "${3:-$1}" > "$P/hooks/test-skill-python-tests-$1.sh"
}
piece_suite 1 "skills/a/ skills/b/"
piece_suite 2 "skills/c/"
LIST="$P/pieces.tsv"
good_list() { printf '# piece\tseconds\tfile\n1\t50\ta/test_a.py\n1\t80\tb/tests/test_b.py\n\n2\t30\tc/test_c.py\n' > "$LIST"; }
check_pieces() { # <limit>: sets out and rc
  out="$(listing "$P/skills" | python3 "$PIECES_PY" check --limit "$1" "$LIST" "$P/hooks" "$P/skills" 2>&1)"; rc=$?
}

good_list
check_pieces 200
[ "$rc" -eq 0 ] && grep -q '^PIECES-OK pieces=2 files=3 largest=1 130s limit=200s$' <<< "$out" && ok \
  || bad "a list holding every file once, each piece with its suite and under the limit, passes (rc=$rc)" "$out"

check_pieces 120
[ "$rc" -eq 1 ] && grep -q 'piece 1' <<< "$out" && grep -q '130' <<< "$out" \
  && grep -q 'move a/test_a.py (50s) to piece 2' <<< "$out" && ok \
  || bad "a piece whose recorded cost is over the limit fails, naming the file to move and the piece to take it (rc=$rc)" "$out"

printf '1\t50\ta/test_a.py\n1\t80\tb/tests/test_b.py\n2\t130\tc/test_c.py\n' > "$LIST"
check_pieces 120
[ "$rc" -eq 1 ] && grep -q 'c/test_c.py' <<< "$out" && grep -q 'alone' <<< "$out" && ok \
  || bad "a file whose own cost is over the limit fails, saying no piece can hold it (rc=$rc)" "$out"

good_list
printf 'def test_x():\n    pass\n' > "$P/skills/c/test_new.py"
check_pieces 200
[ "$rc" -eq 1 ] && grep -q 'c/test_new.py' <<< "$out" && grep -q 'in no piece' <<< "$out" && grep -q 'piece 2' <<< "$out" && ok \
  || bad "a test file on disk that no piece lists fails by name, offering the cheapest piece (rc=$rc)" "$out"
rm -f "$P/skills/c/test_new.py"

printf '2\t50\ta/test_a.py\n' >> "$LIST"
check_pieces 200
[ "$rc" -eq 1 ] && grep -q 'a/test_a.py' <<< "$out" && grep -q 'in two pieces' <<< "$out" && ok \
  || bad "a test file listed in two pieces fails by name, since it would run twice (rc=$rc)" "$out"

good_list
printf '1\t50\ta/test_a.py\n' >> "$LIST"
check_pieces 200
[ "$rc" -eq 1 ] && grep -q 'a/test_a.py' <<< "$out" && grep -q 'listed 2 times' <<< "$out" && ok \
  || bad "a test file listed twice in one piece fails by name (rc=$rc)" "$out"

good_list
printf '2\t5\tc/test_gone.py\n' >> "$LIST"
check_pieces 200
[ "$rc" -eq 1 ] && grep -q 'c/test_gone.py' <<< "$out" && grep -q 'not on disk' <<< "$out" && ok \
  || bad "a listed test file that is not on disk fails by name, never a piece that runs nothing (rc=$rc)" "$out"

good_list
printf '2\tfast\tc/test_c.py\n' > "$LIST"
check_pieces 200
[ "$rc" -eq 1 ] && grep -q 'line 1' <<< "$out" && grep -q 'fast' <<< "$out" && ok \
  || bad "a line whose cost is not a number of seconds fails, naming the line (rc=$rc)" "$out"

good_list
rm -f "$P/hooks/test-skill-python-tests-2.sh"
check_pieces 200
[ "$rc" -eq 1 ] && grep -q 'test-skill-python-tests-2.sh' <<< "$out" && ok \
  || bad "a piece with no suite to run it fails, naming the suite to write (rc=$rc)" "$out"
piece_suite 2 "skills/c/"

piece_suite 3 "skills/c/"
check_pieces 200
[ "$rc" -eq 1 ] && grep -q 'test-skill-python-tests-3.sh' <<< "$out" && ok \
  || bad "a piece suite for a piece the list does not name fails by name (rc=$rc)" "$out"
rm -f "$P/hooks/test-skill-python-tests-3.sh"

piece_suite 2 "skills/c/" 1
check_pieces 200
[ "$rc" -eq 1 ] && grep -q 'test-skill-python-tests-2.sh' <<< "$out" && grep -q 'skill_py_run_piece 2' <<< "$out" && ok \
  || bad "a piece suite that runs another piece than its name fails (rc=$rc)" "$out"
piece_suite 2 "skills/c/"

piece_suite 1 "skills/a/"
check_pieces 200
[ "$rc" -eq 1 ] && grep -q 'skills/b/' <<< "$out" && grep -q 'test-skill-python-tests-1.sh' <<< "$out" && ok \
  || bad "a piece suite whose send-gate scans leave out a skill it runs fails, naming the skill (rc=$rc)" "$out"
piece_suite 1 "skills/a/ skills/b/"

# A test that reaches into another skill's folder (a helper it runs from there) is broken by a change
# to that skill too, so its piece has to be sent for that skill as well.
mkdir -p "$P/skills/d"
printf 'import os\nHELPER = os.path.join(os.path.dirname(__file__), "..", "d", "helper.sh")\ndef test_x():\n    pass\n' > "$P/skills/c/test_c.py"
check_pieces 200
[ "$rc" -eq 1 ] && grep -q 'skills/d/' <<< "$out" && grep -q 'test-skill-python-tests-2.sh' <<< "$out" && grep -q 'c/test_c.py' <<< "$out" && ok \
  || bad "a piece whose test names another skill's folder fails unless its send-gate line scans that skill (rc=$rc)" "$out"
piece_suite 2 "skills/c/ skills/d/"
check_pieces 200
[ "$rc" -eq 0 ] && ok \
  || bad "a piece whose send-gate line scans the other skill its test names passes (rc=$rc)" "$out"
piece_suite 2 "skills/c/"
printf 'def test_x():\n    pass\n' > "$P/skills/c/test_c.py"
rmdir "$P/skills/d"

# A file name on disk holding a byte that is not UTF-8 is still named, with the byte shown as U+FFFD,
# as the one file in no piece, rather than crashing the check before it reports anything.
out="$( { listing "$P/skills"; printf 'c/test_\377bad.py\n'; } | PYTHONIOENCODING=utf-8:strict python3 "$PIECES_PY" check --limit 200 "$LIST" "$P/hooks" "$P/skills" 2>&1)"; rc=$?
named="$(printf 'FAIL: c/test_\357\277\275bad.py is a test file on disk in no piece')"
[ "$rc" -eq 1 ] && grep -qF "$named" <<< "$out" && [ "$(grep -c '^FAIL: ' <<< "$out")" = "1" ] && ok \
  || bad "a listed file name that is not UTF-8 is reported by name as the one file in no piece (rc=$rc)" "$out"

out="$(python3 "$PIECES_PY" files "$LIST" 1 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && [ "$out" = "$(printf 'a/test_a.py\nb/tests/test_b.py')" ] && ok \
  || bad "a piece's files are listed in the list's order (rc=$rc)" "$out"
out="$(python3 "$PIECES_PY" files "$LIST" 9 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'piece 9' <<< "$out" && ok \
  || bad "a piece the list does not name has no files and is refused by name (rc=$rc)" "$out"

# The limit is a third of the cost ceiling, read from each number's one home, never a copy here.
out="$(python3 "$PIECES_PY" limit "$P/hooks" 2>&1)"; rc=$?
[ "$rc" -eq 2 ] && grep -q 'SUITE_WALL_DEFAULT' <<< "$out" && ok \
  || bad "a hooks folder holding no wall limit is refused by name, never a limit guessed (rc=$rc)" "$out"
wall="$(sed -n 's/^SUITE_WALL_DEFAULT=\([0-9][0-9]*\)$/\1/p' "$DIR/lib/suite-deadline.sh")"
pct="$(sed -n 's/^[[:space:]]*SUITE_COST_PERCENT=\([0-9][0-9]*\)$/\1/p' "$DIR/run-all-tests.sh")"
limit="$(python3 "$PIECES_PY" limit "$DIR" 2>&1)"; rc=$?
if [ -n "$wall" ] && [ -n "$pct" ] && [ "$rc" -eq 0 ] && [ "$limit" = "$(( wall * pct / 100 / 3 ))" ]; then
  ok
else
  bad "the limit is a third of SUITE_COST_PERCENT of SUITE_WALL_DEFAULT (wall=$wall, percent=$pct, rc=$rc)" "$limit"
fi

# --- the harness each piece suite runs through ---------------------------------------------------
H="$TMP/harness"
mkdir -p "$H"
piece_env=()
run_piece() {
  out="$(env ${piece_env[@]+"${piece_env[@]}"} DIR="$DIR" SKILL_PY_RUNNER="${3:-$RUNNER}" SKILL_PY_PIECES_FILE="$1" SKILL_PY_SKILLS="$TMP" \
    bash -c '. "$DIR/lib/skill-python-tests-harness.sh" && skill_py_run_piece "$1"' _ "$2" 2>&1)"; rc=$?
}
printf 'g\t1\tgood/tests/test_unit.py\ng\t1\tgood/scripts/test_bare.py\nr\t1\tred/test_red.py\n' > "$H/pieces.tsv"
run_piece "$H/pieces.tsv" g
[ "$rc" -eq 0 ] && grep -q '^SUITE-RESULT passed=3 failed=0$' <<< "$out" && [ "$(grep -c '^FILE ' <<< "$out")" = "2" ] && ok \
  || bad "a piece runs exactly its own files and passes when they pass (rc=$rc)" "$out"
run_piece "$H/pieces.tsv" r
[ "$rc" -eq 1 ] && grep -q '^SUITE-RESULT passed=2 failed=1$' <<< "$out" && ok \
  || bad "a piece holding a failing test fails and counts it (rc=$rc)" "$out"
run_piece "$H/pieces.tsv" nothing
[ "$rc" -eq 1 ] && grep -q 'nothing' <<< "$out" && grep -q '^SUITE-RESULT passed=0 failed=1$' <<< "$out" && ok \
  || bad "a piece the list does not name fails, never an empty pass (rc=$rc)" "$out"
printf 's\t1\tslow/test_slow.py\nm\t1\tslow/test_slow.py\nm\t1\tgood/tests/test_unit.py\nx\t1\tslow/test_slow.py\nx\t1\tred/test_red.py\n' > "$H/slow.tsv"
piece_env=("${EARLY_STOP[@]}" LOAD_AVERAGE_CMD="echo 90" LOAD_AVERAGE_CORES=12)
for piece in s m; do
  run_piece "$H/slow.tsv" "$piece"
  [ "$rc" -ne 0 ] && ! grep -q '^ *FAIL\|^SUITE-RESULT' <<< "$out" \
    && grep -q '^STOPPED, UNMEASURED: .*/slow/test_slow.py ' <<< "$out" \
    && grep -q '^SUITE-DEADLINE-UNMEASURED .*test_slow.py.* load average of 90 on 12 cores' <<< "$out" && ok \
    || bad "#5378 piece $piece, holding a file stopped on an overloaded Mac, is unmeasured and never a pass or a failure (rc=$rc)" "$out"
done
run_piece "$H/slow.tsv" x
[ "$rc" -eq 1 ] && ! grep -q '^SUITE-DEADLINE-UNMEASURED' <<< "$out" && grep -q '^SUITE-RESULT passed=2 failed=1$' <<< "$out" && ok \
  || bad "#5378 a piece holding a failure beside an unmeasured file is a failure (rc=$rc)" "$out"
piece_env+=(LOAD_AVERAGE_CMD="echo 3")
run_piece "$H/slow.tsv" s
[ "$rc" -eq 1 ] && ! grep -q 'UNMEASURED' <<< "$out" && grep -q '^SUITE-RESULT passed=1 failed=1$' <<< "$out" && ok \
  || bad "#5378 a piece whose file is stopped on a Mac that is not overloaded is a failure (rc=$rc)" "$out"
piece_env=()
cat > "$H/unsaid-runner.py" <<'PY'
import sys
for f in sys.argv[1:]:
    print(f"FILE {f} passed=1 failed=0")
print("PY-TESTS-RESULT passed=2 failed=0 unmeasured=1")
sys.exit(3)
PY
run_piece "$H/pieces.tsv" g "$H/unsaid-runner.py"
[ "$rc" -eq 1 ] && grep -q '^SUITE-RESULT passed=3 failed=1$' <<< "$out" && ok \
  || bad "#5378 a runner that counts an unmeasured file without saying which is a failure, never a pass (rc=$rc)" "$out"
# A runner that reports fewer files than the piece names cannot pass it (L288).
cat > "$H/short-runner.py" <<'PY'
import sys
print(f"FILE {sys.argv[1]} passed=1 failed=0")
print("PY-TESTS-RESULT passed=1 failed=0")
PY
run_piece "$H/pieces.tsv" g "$H/short-runner.py"
[ "$rc" -eq 1 ] && grep -q 'test_bare.py' <<< "$out" && ok \
  || bad "a piece whose runner reported fewer files than it names fails, naming the one not run (rc=$rc)" "$out"

# --- the real list ------------------------------------------------------------------------------
expected="$(listing "$SKILLS" | grep -c . || true)"
limit="$(python3 "$PIECES_PY" limit "$DIR" 2>&1)" || limit=""
if [ "$expected" -eq 0 ]; then
  bad "no Python test file exists under $SKILLS, so the pieces would prove nothing"
elif [ -z "$limit" ]; then
  bad "the limit for one piece could not be read from lib/suite-deadline.sh and run-all-tests.sh"
else
  out="$(listing "$SKILLS" | python3 "$PIECES_PY" check --limit "$limit" "$DIR/lib/skill-python-tests-pieces.tsv" "$DIR" "$SKILLS" 2>&1)"; rc=$?
  if [ "$rc" -eq 0 ]; then
    ok
    printf '%s\n' "$out" | grep '^PIECE\|^PIECES-OK'
  else
    bad "the real pieces list holds every one of the $expected test files under $SKILLS once, each piece under ${limit}s (rc=$rc)" "$out"
  fi
fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
