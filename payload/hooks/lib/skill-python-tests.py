#!/usr/bin/env python3
import importlib.util
import inspect
import os
import subprocess
import sys
import unittest

SKIP_DIRS = {"__pycache__", "node_modules", ".git"}
RESULT_MARK = "FILE-RESULT"
LOAD_READER = os.path.join(os.path.dirname(os.path.abspath(__file__)), "load-average.sh")
READ_LOAD = """. "$1" || exit 1
load="$(load_average_one_minute)"; cores="$(load_average_cores)"
if load_average_busy "$load" "$cores"; then busy=yes; else busy=no; fi
printf 'load=%s\\ncores=%s\\nbusy=%s\\n' "$load" "$cores" "$busy"
"""
EXIT_UNMEASURED = 3


def is_test_file(name: str) -> bool:
    return name.endswith(".py") and (name.startswith("test_") or name.endswith("_test.py"))


def find_test_files(folder: str) -> list:
    found = []
    for root, dirs, files in os.walk(folder):
        dirs[:] = sorted(d for d in dirs if d not in SKIP_DIRS)
        found.extend(os.path.join(root, f) for f in sorted(files) if is_test_file(f))
    return found


def count_methods(result: unittest.TestResult) -> tuple:
    """Passed and failed, counted in test methods, the unit testsRun counts (claude-config#1855).

    unittest adds one entry to failures or errors per failing subTest while testsRun counts the
    method once, so subtracting the first from the second went negative (`passed=-12 failed=37`). A
    method fails once however many of its subTests fail, error or unexpectedly succeed. A method
    skipped as a whole is neither passed nor failed; one whose subTests skip but which itself ran
    and failed nothing counts as passed. A failure outside any method (setUpClass, setUpModule and
    their teardowns, which unittest records against a stand in rather than a test) is one failure
    each, and runs no method, so it takes nothing from the pass count.
    """
    failed_methods = set()
    outside = 0
    for test, _ in result.failures + result.errors + [(t, None) for t in result.unexpectedSuccesses]:
        owner = getattr(test, "test_case", test)  # a subTest's method
        if isinstance(owner, unittest.TestCase):
            failed_methods.add(owner)
        else:
            outside += 1
    skipped_methods = {
        test for test, _ in result.skipped
        if isinstance(test, unittest.TestCase) and getattr(test, "test_case", None) is None
    } - failed_methods
    return result.testsRun - len(failed_methods) - len(skipped_methods), len(failed_methods) + outside


def run_one(path: str) -> int:
    """Child mode: load one file, run its tests, print its count line last."""
    sys.dont_write_bytecode = True
    folder = os.path.dirname(path)
    sys.path.insert(0, folder)
    os.chdir(folder)
    failed_to_load = 0
    suite = unittest.TestSuite()
    try:
        spec = importlib.util.spec_from_file_location("skill_test_module", path)
        module = importlib.util.module_from_spec(spec)
        sys.modules["skill_test_module"] = module
        spec.loader.exec_module(module)
    except KeyboardInterrupt:
        raise
    except BaseException as exc:  # an import that fails or exits is this file's failure, by name
        print(f"ERROR: {path} could not be imported: {type(exc).__name__}: {exc}")
        import traceback
        traceback.print_exc(file=sys.stdout)
        print(f"{RESULT_MARK} passed=0 failed=1")
        return 1

    suite.addTests(unittest.defaultTestLoader.loadTestsFromModule(module))
    for name, obj in sorted(vars(module).items()):
        if not (name.startswith("test_") and inspect.isfunction(obj)):  # a helper like testdata() is not a test
            continue
        if obj.__module__ != module.__name__:
            continue  # imported from elsewhere, not a test of this file
        required = [
            p.name for p in inspect.signature(obj).parameters.values()
            if p.default is p.empty and p.kind in (p.POSITIONAL_ONLY, p.POSITIONAL_OR_KEYWORD, p.KEYWORD_ONLY)
        ]
        if required:
            print(f"FAIL: {name} in {path} asks for {', '.join(required)}, which this runner cannot "
                  f"supply (pytest and its fixtures are not installed). Build the value inside the test.")
            failed_to_load += 1
            continue
        suite.addTest(unittest.FunctionTestCase(obj, description=f"{name} ({os.path.basename(path)})"))

    result = unittest.TextTestRunner(stream=sys.stdout, verbosity=2).run(suite)
    passed, failed = count_methods(result)
    failed += failed_to_load
    if result.testsRun == 0 and failed == 0:
        print(f"FAIL: {path} holds no tests, so nothing in it ran. Refusing to report it as passing.")
        failed += 1
    sys.stdout.flush()
    print(f"{RESULT_MARK} passed={passed} failed={failed}")
    return 0 if failed == 0 else 1


def parse_result(text: str):
    for line in reversed(text.splitlines()):
        if line.startswith(RESULT_MARK + " "):
            try:
                fields = dict(part.split("=", 1) for part in line.split()[1:])
                return int(fields["passed"]), int(fields["failed"])
            except (KeyError, ValueError):
                return None
    return None


def load_at_stop() -> tuple:
    if not os.path.isfile(LOAD_READER):
        return False, f"The load average could not be read ({LOAD_READER} is missing)"
    try:
        proc = subprocess.run(["bash", "-c", READ_LOAD, "read-load", LOAD_READER],
                              capture_output=True, text=True, timeout=60, errors="replace")
    except (OSError, subprocess.TimeoutExpired) as exc:
        return False, f"The load average could not be read ({type(exc).__name__})"
    read = dict(line.split("=", 1) for line in proc.stdout.splitlines() if "=" in line)
    load, cores = read.get("load"), read.get("cores")
    if not load:
        return False, "The load average could not be read"
    if not cores:
        return False, f"The load average was {load}, but the core count could not be read"
    if read.get("busy") == "yes":
        return True, f"a load average of {load} on {cores} cores"
    return False, f"The load average was {load} on {cores} cores, not more than the machine has cores"


def main(argv: list) -> int:
    if len(argv) >= 2 and argv[0] == "--one":
        return run_one(os.path.abspath(argv[1]))
    if not argv:
        print("usage: skill-python-tests.py <folder or test file> [<folder or test file> ...]", file=sys.stderr)
        return 2
    missing = [f for f in argv if not os.path.isdir(f) and not os.path.isfile(f)]
    if missing:
        print(f"skill-python-tests: no such folder or file: {', '.join(missing)}. Refusing to treat "
              f"it as a folder with no tests.", file=sys.stderr)
        return 2
    not_tests = [f for f in argv if os.path.isfile(f) and not is_test_file(os.path.basename(f))]
    if not_tests:
        print(f"skill-python-tests: not a test file (test_*.py or *_test.py): {', '.join(not_tests)}. "
              f"Refusing to run it as one.", file=sys.stderr)
        return 2

    raw_timeout = os.environ.get("SKILL_PY_TESTS_TIMEOUT", "300")
    try:
        timeout = float(raw_timeout)
        if timeout <= 0:
            raise ValueError
    except ValueError:
        print(f"skill-python-tests: SKILL_PY_TESTS_TIMEOUT must be a number of seconds above 0, "
              f"not {raw_timeout!r}.", file=sys.stderr)
        return 2
    files = []
    for f in argv:
        if os.path.isfile(f):
            files.append(os.path.abspath(f))
        else:
            files.extend(find_test_files(os.path.abspath(f)))
    total_pass = total_fail = total_unmeasured = 0
    if not files:
        print(f"FAIL: found no test files (test_*.py or *_test.py) under {', '.join(argv)}. "
              f"Refusing to report an empty run as a pass.")
        total_fail = 1
    for path in files:
        unmeasured = False
        try:
            proc = subprocess.run(
                [sys.executable, "-B", os.path.abspath(__file__), "--one", path],
                capture_output=True, text=True, timeout=timeout, errors="replace"
            )
            text = proc.stdout + proc.stderr
            counts = parse_result(proc.stdout)
            if counts is None:
                text += (f"\nFAIL: {path} ended without reporting a count (exit {proc.returncode}), "
                         f"so how many of its tests ran is unknown.")
                counts = (0, 1)
            elif proc.returncode != 0 and counts[1] == 0:
                text += f"\nFAIL: {path} reported no failures but its process exited {proc.returncode}."
                counts = (counts[0], 1)
        except subprocess.TimeoutExpired:
            unmeasured, load_said = load_at_stop()
            if unmeasured:
                text = (f"STOPPED, UNMEASURED: {path} was still running after {timeout:g}s (SKILL_PY_TESTS_TIMEOUT) "
                        f"and was ended, at {load_said}, more than the machine has cores. It is neither passed nor "
                        f"failed. Run it again on a quieter machine to judge it.")
                counts = (0, 0)
            else:
                text = (f"FAIL: {path} was still running after {timeout:g}s (SKILL_PY_TESTS_TIMEOUT) and was ended.\n"
                        f"  {load_said}, so this is not excused as load.")
                counts = (0, 1)
        p, f = counts
        total_pass += p
        total_fail += f
        total_unmeasured += unmeasured
        print(f"FILE {path} passed={p} failed={f}{' unmeasured=1' if unmeasured else ''}")
        if f or unmeasured:
            print(text.rstrip())
    print(f"passed: {total_pass}, failed: {total_fail}"
          + (f", stopped and unmeasured: {total_unmeasured}" if total_unmeasured else ""))
    print(f"PY-TESTS-RESULT passed={total_pass} failed={total_fail}"
          + (f" unmeasured={total_unmeasured}" if total_unmeasured else ""))
    if total_fail:
        return 1
    return EXIT_UNMEASURED if total_unmeasured else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
