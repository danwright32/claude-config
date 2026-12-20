#!/usr/bin/env bash
# No hook or mod waits for its own call to reach the session's transcript, except through the one
# shared reader, payload/hooks/lib/session_record.py (claude-config#4585).
#
# Claude Code can write a call to the transcript after that call's hooks have ended, so a hook
# that sleeps and looks again until its own call is there waits for something that may never come
# while it runs, and one that refuses when the wait runs out refuses every such call. The shared
# reader holds the one bounded wait and never turns it into a refusal.
#
# WHAT IS LOOKED FOR is the shape such a wait takes: a loop that sleeps, in code that names the
# transcript or the call's id.
#   A .py file is parsed: a for or while loop whose body calls something named for sleeping
#     (wait_once, or any name ending in sleep), in a function that names the transcript or the
#     call's id (an identifier, attribute or string holding "transcript", "tool_use_id" or
#     "toolUseId"; for a loop outside any function, the loop itself must name one).
#   Any other file (shell, TypeScript, python written inside a shell hook) is read as lines with
#     comments taken off: a line that sleeps, with a loop opening and one of those names within
#     WINDOW lines of it either way.
# It is a match on text, so it proves the shape is absent, never that no code waits by another
# route: a loop that sleeps through a helper named for something else is not seen.
#
# Every file under payload/hooks and payload/mods is read, found on disk and never listed, but
# suites (test-*), fixtures, type declarations and the shared reader itself. There is no list of
# files let off: a finding is fixed by asking the shared reader, or the rule here is made to tell
# the two shapes apart.
# Run at the opening check whenever a branch changes a file under payload/hooks or payload/mods,
# which this suite reads whole without naming the file changed (lib/pr-opening-check.sh,
# claude-config#5482).
OPENING_CHECK_WHEN_CHANGED="payload/hooks/"
OPENING_CHECK_WHEN_CHANGED="payload/mods/"
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-own-call-wait.XXXXXX")"
case "${WORK%/}" in
  ''|/|"${HOME%/}")
    echo "FAIL: $(basename "$0"): refusing to run: the throwaway directory came back as '$WORK'."
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1 ;;
esac
trap 'rm -rf "$WORK"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }

cat > "$WORK/scan.py" <<'PY'
"""Prints one line a finding, <file>:<line>: <what>, for every loop that sleeps in code naming the
transcript or the call's id, in the files and folders given. Exit 0 with none, 1 with any."""
import ast, os, re, sys

WINDOW = 12
NAMES = re.compile(r"transcript|tool_use_id|toolUseId", re.I)
SLEEPS = re.compile(r"(?:^|[^A-Za-z0-9_])(?:time\.sleep|_sleep|wait_once|[A-Za-z_$.]*\.sleep|setTimeout)\s*\("
                    r"|(?:^|[;&|({]|\bdo\b|\bthen\b)\s*sleep\s+[\"'$0-9.]")
LOOPS = re.compile(r"^\s*(?:for|while|until)\b.*(?:;\s*do\b|\bdo\s*$|:\s*$|\{\s*$)|^\s*(?:for|while|until)\b[^#]*$"
                   r"|\b(?:for|while)\s*\(|\bdo\s*\{")
SKIP_DIRS = {"fixtures", "node_modules", "types", "__pycache__"}


def is_sleep(node):
    if not isinstance(node, ast.Call):
        return False
    f = node.func
    name = f.id if isinstance(f, ast.Name) else f.attr if isinstance(f, ast.Attribute) else ""
    return name in ("wait_once",) or name.lower().endswith("sleep")


def names_record(node):
    for n in ast.walk(node):
        words = (n.id if isinstance(n, ast.Name) else n.attr if isinstance(n, ast.Attribute)
                 else n.arg if isinstance(n, (ast.arg, ast.keyword)) and n.arg
                 else n.value if isinstance(n, ast.Constant) and isinstance(n.value, str) else "")
        if words and NAMES.search(words):
            return True
    return False


def scan_python(path, text):
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return scan_lines(path, text)
    out = set()
    kinds = (ast.For, ast.While, ast.AsyncFor)

    def loops(node, named):
        """Every sleeping loop under node, where the function around it, or the loop, names the record."""
        for child in ast.iter_child_nodes(node):
            if isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef)):
                loops(child, names_record(child))
                continue
            if isinstance(child, kinds) and (named or names_record(child)):
                sleeps = [n for n in ast.walk(child) if is_sleep(n)]
                if sleeps:
                    out.add((sleeps[0].lineno, "a loop that sleeps, in code that names the transcript or the call's id"))
            loops(child, named)

    loops(tree, False)
    return sorted(out)


def bare(line, hashes):
    """The line with a trailing comment taken off: // always, # where the file's comments are #."""
    line = re.sub(r"(^|\s)//.*$", "", line)
    if hashes:
        line = re.sub(r"(^|\s)#.*$", "", line)
    return line


def scan_lines(path, text):
    hashes = not path.endswith((".ts", ".tsx", ".js", ".mjs"))
    lines = [bare(l, hashes) for l in text.splitlines()]
    out = []
    for i, line in enumerate(lines):
        if not SLEEPS.search(line):
            continue
        near = lines[max(0, i - WINDOW):i + WINDOW + 1]
        if any(LOOPS.search(l) for l in near) and any(NAMES.search(l) for l in near):
            out.append((i + 1, "a sleep with a loop and the transcript or the call's id within %d lines" % WINDOW))
    return out


def files(roots):
    for root in roots:
        if os.path.isfile(root):
            yield root
            continue
        for folder, dirs, names in os.walk(root):
            dirs[:] = sorted(d for d in dirs if d not in SKIP_DIRS and d != "tests")
            for name in sorted(names):
                if name.startswith("test-") or ".test." in name or name.endswith(".d.ts"):
                    continue
                if name.endswith((".py", ".sh", ".ts", ".tsx", ".js", ".mjs")):
                    yield os.path.join(folder, name)


found = 0
shared = os.environ.get("SHARED_READER", "")
for path in files(sys.argv[1:]):
    if shared and os.path.realpath(path) == os.path.realpath(shared):
        continue
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            text = fh.read()
    except OSError as err:
        print("%s:0: could not be read (%s)" % (path, err.strerror))
        found += 1
        continue
    for line, what in (scan_python(path, text) if path.endswith(".py") else scan_lines(path, text)):
        print("%s:%d: %s" % (path, line, what))
        found += 1
sys.exit(1 if found else 0)
PY
scan(){ python3 "$WORK/scan.py" "$@"; }

# ---- the rule is seen to fire on each shape, and to stay quiet on what is not one ----
F="$WORK/shapes"; mkdir -p "$F"
cat > "$F/waits.py" <<'PY'
import time
def read_reviews(path, call):
    for wait in (0, 0.1, 0.2):
        if wait:
            time.sleep(wait)
        with open(path, "rb") as handle:
            if any(call.encode() in raw for raw in handle):
                return True
    raise SystemExit("the session's transcript %s does not hold this call" % path)
PY
cat > "$F/waits-seam.py" <<'PY'
def seen(payload, wait_once):
    while not holds(payload["transcript_path"], payload["tool_use_id"]):
        wait_once(0.5)
PY
# The loop and sleep words of the shell shapes are assembled, so this suite holds no wait of its
# own for the scan of suites (payload/hooks/test-hand-rolled-wait.sh) to find.
_F='fo''r'; _W='whi''le'; _S='sle''ep'
# shellcheck disable=SC2016  # the fixture's own variables, expanded by nothing here
printf 'transcript="$(jq -r .transcript_path <<<"$payload")"\n%s i in 1 2 3; do\n  grep -q "$use_id" "$transcript" && break\n  %s 0.5\ndone\n' "$_F" "$_S" > "$F/waits.sh"
cat > "$F/waits-inline.sh" <<'SH'
verdict="$(printf '%s' "$payload" | python3 -c '
import json, sys, time
d = json.load(sys.stdin)
for delay in (0.1, 0.2):
    if d["tool_use_id"] in open(d["transcript_path"]).read():
        break
    time.sleep(delay)
')"
SH
cat > "$F/waits.ts" <<'TS'
const seen = async ($: EngineInterface, transcriptPath: string, toolUseId: string) => {
  while (!(await holds($, transcriptPath, toolUseId))) {
    await $.clock.sleep(200)
  }
}
TS
cat > "$F/lock.py" <<'PY'
import fcntl, time
def lock(fd, deadline):
    while True:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            return None
        except BlockingIOError:
            if time.time() >= deadline:
                return "the record was held by another check"
            time.sleep(0.02)
PY
cat > "$F/once.py" <<'PY'
import time
def settle(payload):
    time.sleep(0.2)
    return open(payload["transcript_path"]).read()
PY
# shellcheck disable=SC2016
printf '# Waits for the transcript in a comment only, which is no code.\n%s kill -0 "$pid" 2>/dev/null; do %s 0.1; done\n' "$_W" "$_S" > "$F/poll.sh"
cat > "$F/shared.py" <<'PY'
def read_to_call(record, sleep):
    for wait in (0.1, 0.2):
        sleep(wait)
        record.read_transcript()
PY
for shape in waits.py waits-seam.py waits.sh waits-inline.sh waits.ts; do
  out="$(scan "$F/$shape")"; rc=$?
  check_eq "a loop that sleeps for its own call is found: $shape" "1" "$rc"
  case "$out" in "$F/$shape:"[0-9]*": "*) ok ;; *) bad "the finding names the file and the line: $shape (got '$out')" ;; esac
done
for shape in lock.py once.py poll.sh; do
  out="$(scan "$F/$shape")"; rc=$?
  check_eq "what is not such a wait is not found: $shape ($out)" "0" "$rc"
done
out="$(scan "$F/shared.py")"; rc=$?
check_eq "the shared reader's own shape is one the rule finds" "1" "$rc"
out="$(SHARED_READER="$F/shared.py" scan "$F")"; rc=$?
check_eq "and the shared reader is the one file it passes over" "5" "$(printf '%s\n' "$out" | grep -c .)"
case "$out" in *"shared.py"*) bad "the shared reader was reported" ;; *) ok ;; esac
# A suite, a fixture and a type declaration are not hooks.
mkdir -p "$F/tree/fixtures" "$F/tree/tests" "$F/tree/types"
cp "$F/waits.py" "$F/tree/test-waits.py"; cp "$F/waits.py" "$F/tree/fixtures/waits.py"
cp "$F/waits.ts" "$F/tree/tests/waits.ts"; cp "$F/waits.ts" "$F/tree/types/index.d.ts"
out="$(scan "$F/tree")"; rc=$?
check_eq "suites, fixtures and type declarations are not read ($out)" "0" "$rc"
cp "$F/waits.py" "$F/tree/hook.py"
out="$(scan "$F/tree")"; rc=$?
check_eq "and a hook beside them is" "1" "$rc"

# ---- the real tree ----
SHARED="$ROOT/payload/hooks/lib/session_record.py"
[ -f "$SHARED" ] && ok || bad "payload/hooks/lib/session_record.py is missing, so no hook has a shared reader to ask"
read_count="$(python3 - "$ROOT/payload/hooks" "$ROOT/payload/mods" <<'PY'
import os, sys
n = 0
for root in sys.argv[1:]:
    for folder, dirs, names in os.walk(root):
        n += sum(1 for name in names if name.endswith((".py", ".sh", ".ts", ".tsx", ".js", ".mjs")))
print(n)
PY
)"
# A scan that read nothing would pass, so the tree it reads must be the one with the hooks in it.
if [ "${read_count:-0}" -ge 100 ]; then ok; else bad "payload/hooks and payload/mods hold only ${read_count:-0} source files, so the scan is not reading the real tree"; fi
out="$(SHARED_READER="$SHARED" scan "$ROOT/payload/hooks" "$ROOT/payload/mods")"; rc=$?
if [ "$rc" -eq 0 ]; then
  ok
else
  bad "a hook or mod waits for its own call to reach the transcript outside lib/session_record.py. Claude Code can write the call after its hooks have ended, so ask session_record.read_to_call for the bounded wait and go on when it answers False"
  printf '%s\n' "$out" | sed "s|$ROOT/||"
fi
# The hooks that look in a transcript for their own call or line ask the shared reader for it.
for user in payload/hooks/lib/review-agents.py payload/hooks/builder-model-gate.sh payload/hooks/lib/announce-approval.py \
            payload/hooks/limit-messages.py; do
  if grep -q 'session_record' "$ROOT/$user"; then ok; else bad "$user no longer asks lib/session_record.py for the session's record"; fi
done

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
