#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOL="$ROOT/tools/run-forms.py"
refuse(){
  echo "FAIL: $(basename "$0"): $1"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
stop_left(){
  local file pid
  for file in "$FAKES"/pid.*; do
    [ -f "$file" ] || continue
    pid="$(cat "$file")"
    case "$pid" in ''|*[!0-9]*) continue ;; esac
    kill -9 "$pid" 2>/dev/null
  done
  return 0
}
TEMP_ROOT="$(cd "${TMPDIR:-/tmp}" 2>/dev/null && pwd -P)" || TEMP_ROOT=""
[ -n "$TEMP_ROOT" ] || refuse "the temp folder '${TMPDIR:-/tmp}' could not be opened, so this suite has nowhere to make its throwaway folder. Nothing was made and nothing is removed."
made="$(mktemp -d "$TEMP_ROOT/test-run-forms.XXXXXXXX" 2>&1)"
made_rc=$?
[ "$made_rc" -eq 0 ] || refuse "mktemp could not make this suite's throwaway folder under $TEMP_ROOT (exit $made_rc: $made). Nothing was made and nothing is removed."
[ -n "$made" ] || refuse "mktemp named no throwaway folder for this suite under $TEMP_ROOT. Nothing is removed."
[ -d "$made" ] || refuse "mktemp named '$made' as this suite's throwaway folder, and that is no folder. Nothing is removed."
WORK="$(cd "${made:?}" && pwd -P)" || WORK=""
case "$WORK" in
  "$TEMP_ROOT"/test-run-forms.?*) ;;
  *) refuse "this suite's throwaway folder '$made' is '$WORK' on disk, which is not one it made under $TEMP_ROOT. It is left as it is: nothing is removed." ;;
esac
FAKES="$WORK/fakes"
trap 'stop_left; rm -rf "$WORK"' EXIT
mkdir -p "$FAKES" "$WORK/tmp" || refuse "the folders for the stand ins could not be made in $WORK, the throwaway folder mktemp had made for this suite. That folder is removed now, with whatever of them was made."

pass=0; fail=0
check(){ if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:3000}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (should not contain '$2')"; echo "  actual: ${3:0:3000}"; fi; }
is(){ if [ "$2" == "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected: $2"; echo "  actual: ${3:0:3000}"; fi; }
exits(){ if [ "$2" -eq "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: exit $3, expected $2"; echo "  output: ${4:0:3000}"; fi; }

cat > "$FAKES/shell" <<'SH'
#!/bin/sh
here=${0%/*}
shell=$1
text=$2
name=${PWD##*/}
mark(){
  echo "$1" > "$here/new.$name"
  mv "$here/new.$name" "$here/pid.$name"
}
case $text in
  compgen\ -b*|print\ -l\ --*)
    if [ -f "$here/lists-fail.$shell" ]; then
      cat "$here/lists-fail.$shell" >&2
      exit 1
    fi
    cat "$here/lists.$shell"
    exit 0 ;;
  'echo "$BASH_VERSION"'|'echo "$ZSH_VERSION"')
    cat "$here/version.$shell"
    exit 0 ;;
esac
echo "$shell $text" >> "$here/calls.log"
case $text in
  run) sh tools/writes.sh ;;
  run-elsewhere) cd other && sh ../tools/writes.sh ;;
  hang) mark $$; exec sleep 20 ;;
  hang-for-long) mark $$; exec sleep 120 ;;
  run-then-hang) sh tools/writes.sh; mark $$; exec sleep 20 ;;
  leave) sh -c 'while kill -0 "$PPID" 2>/dev/null; do sleep 0.01; done; echo "$$" > "$1/new.$2"; mv "$1/new.$2" "$1/pid.$2"; exec sleep 20' sh "$here" "$name" & ;;
esac
exit 0
SH

cat > "$FAKES/sandbox-held" <<'SH'
#!/bin/sh
fence=$(printf '%s\n' "$2" | sed -n 's/.*(allow file-write\* (subpath "\([^"]*\)").*/\1/p')
shift 2
count=$#
while [ "$count" -gt 0 ]; do
  arg=$1
  shift
  case $arg in
    "$fence"/*) set -- "$@" "$arg" ;;
    /*) if [ -x "$arg" ]; then set -- "$@" "$arg"; else set -- "$@" /dev/null/outside; fi ;;
    *) set -- "$@" "$arg" ;;
  esac
  count=$((count - 1))
done
exec "$@"
SH

cat > "$FAKES/sandbox-open" <<'SH'
#!/bin/sh
shift 2
exec "$@"
SH

cat > "$FAKES/sandbox-shut" <<'SH'
#!/bin/sh
exit 1
SH
chmod +x "$FAKES/shell" "$FAKES/sandbox-held" "$FAKES/sandbox-open" "$FAKES/sandbox-shut"

cat > "$WORK/drive.py" <<'PY'
import importlib.util
import json
import os
import sys
import tempfile

spec = importlib.util.spec_from_file_location("run_forms", os.environ["RUN_FORMS_TOOL"])
tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tool)
for shell in tool.SHELLS:
    tool.SHELLS[shell]["run"] = [os.environ["FAKE_SHELL"], shell]
tool.SANDBOX = os.environ["FAKE_SANDBOX"]
sys.platform = os.environ["FAKE_PLATFORM"]
mode = sys.argv[1]
rest = sys.argv[2:]


def fence_made():
    return os.path.realpath(tempfile.mkdtemp(prefix="fence."))


def said_started(number, shell):
    return os.path.join(os.path.dirname(os.environ["FAKE_SHELL"]), f"pid.c{number}-{shell}")


def past_once(reached):
    polls = []

    def clock():
        polls.append(1)
        return 100.0 if len(polls) > 1 and (os.path.exists(reached) or len(polls) > 6000) else 0.0

    return clock


if mode == "main":
    sys.argv = ["run-forms.py"] + rest
    sys.exit(tool.main())

if mode == "clocked":
    real = tool.measure

    def clocked(fence, number, shell, text, limit):
        return real(fence, number, shell, text, limit, clock=past_once(said_started(number, shell)))

    tool.measure = clocked
    sys.argv = ["run-forms.py"] + rest
    sys.exit(tool.main())

if mode == "fence":
    print("held" if tool.fence_holds(fence_made()) else "not held")

if mode == "stopped":
    shell, text = rest
    fence = fence_made()
    got = tool.measure(fence, 1, shell, text, 5.0, clock=past_once(said_started(1, shell)))
    print(json.dumps(got), "left:", os.listdir(fence))

if mode == "ran":
    shell, text = rest
    fence = fence_made()
    print(json.dumps(tool.measure(fence, 1, shell, text, 5.0, clock=lambda: 0.0)), "left:", os.listdir(fence))

if mode == "again":
    first = {
        "hang": {"ran": False, "in": None, "hung": True},
        "run-then-hang": {"ran": True, "in": ".", "hung": True},
        "run": {"ran": True, "in": ".", "hung": False},
    }
    calls = []

    def stub(fence, number, shell, text, limit):
        calls.append(f"call {number} {shell} {text} {limit}")
        if str(number).endswith("-again"):
            return {"ran": shell == "bash", "in": "." if shell == "bash" else None, "hung": shell != "bash"}
        return dict(first[text])

    tool.measure = stub
    results = tool.measure_all([("asked", text) for text in rest], 2, 1.5, 9.5)
    for call in sorted(calls):
        print(call)
    for number, shell in sorted(results):
        print(f"result {rest[number]} {shell} {json.dumps(results[(number, shell)])}")

if mode == "list":
    forms = tool.build()
    at = {text: n for n, (_, text) in enumerate(forms)}
    results = {(n, shell): {"ran": False, "in": None, "hung": False} for n in range(len(forms)) for shell in tool.SHELLS}
    results[(at["zzone bash tools/writes.sh"], "bash")] = {"ran": False, "in": None, "hung": True}
    results[(at["zzrun bash tools/writes.sh"], "bash")] = {"ran": True, "in": ".", "hung": False}
    results[(at["zzrun bash tools/writes.sh"], "zsh")] = {"ran": True, "in": ".", "hung": True}
    results[(at["zzrun tools/writes.sh"], "zsh")] = {"ran": True, "in": "other", "hung": False}
    with open(rest[0], "w") as out:
        out.write(tool.as_text(tool.as_list(forms, results, "2026-01-01")))
    print(len(forms))

if mode == "show":
    listed = tool.read_list(rest[0])
    rows = {row["form"]: row for row in listed["forms"]}
    print(f"stopped={listed['quiet']['hung']} rows={len(rows)} quiet={listed['quiet']['forms']} bash={listed['shells']['bash']['prints']} zsh={listed['shells']['zsh']['prints']}")
    print(json.dumps(rows["zzrun bash tools/writes.sh"]))
    print(json.dumps(rows["zzrun tools/writes.sh"]))
PY

driven(){
  out="$(RUN_FORMS_TOOL="$TOOL" FAKE_SHELL="$FAKES/shell" FAKE_SANDBOX="${SANDBOX_AS:-$FAKES/sandbox-held}" FAKE_PLATFORM="${PLATFORM_AS:-darwin}" TMPDIR="$WORK/tmp" "$@" 2>"$WORK/err")"
  rc=$?
  err="$(cat "$WORK/err")"
}
drive(){ driven python3 -B "$WORK/drive.py" "$@"; }
drive_within(){
  local seconds="$1"
  shift
  driven bash "$ROOT/payload/hooks/lib/run-with-limit.sh" "$seconds" python3 -B "$WORK/drive.py" "$@"
}
lists(){
  printf 'source\neval\n---\ntime\n---\nerrexit\n---\nextglob\n' > "$FAKES/lists.bash"
  printf 'source\nnoglob\n---\nzzone\nzzrun\n---\nerrexit\n' > "$FAKES/lists.zsh"
  printf '3.2.57\n' > "$FAKES/version.bash"
  printf '5.9\n' > "$FAKES/version.zsh"
  rm -f "$FAKES"/lists-fail.*
}
fresh(){
  stop_left
  rm -f "$FAKES"/pid.* "$FAKES/calls.log"
}
calls(){ if [ -f "$FAKES/calls.log" ]; then grep -c "$1" "$FAKES/calls.log"; else echo 0; fi; }
gone(){
  local pid state tries=0
  pid="$(cat "$1" 2>/dev/null)"
  case "$pid" in ''|*[!0-9]*) return 1 ;; esac
  while :; do
    state="$(ps -o stat= -p "$pid" 2>/dev/null | tr -d ' ')"
    case "$state" in ''|Z*) return 0 ;; esac
    tries=$((tries + 1))
    [ "$tries" -lt 200 ] || return 1
    sleep 0.05
  done
}
stopped_is(){
  if [ ! -s "$2" ]; then
    fail=$((fail + 1)); echo "FAIL: $1"; echo "  the run never said it had started: $2 was never written"
  elif gone "$2"; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1)); echo "FAIL: $1"; echo "  the program $(cat "$2") that $2 names is still running"
  fi
}
started(){
  local file names=""
  for file in "$FAKES"/pid.*; do
    [ -f "$file" ] && names="$names ${file##*/}"
  done
  echo "${names# }"
}
left_in_tmp(){ find "$WORK/tmp" -mindepth 1 -maxdepth 1 -name 'run-forms*' | wc -l | tr -d ' '; }

lists
drive main --built
exits "the forms are built from stand in lists" 0 "$rc" "$err"
check "a word a shell lists is built in front of a run" '{"family": "word", "form": "zzrun bash tools/writes.sh"}' "$out"
check "an option a shell lists is built" '{"family": "option", "form": "bash -O extglob tools/writes.sh"}' "$out"

echo "bash: compgen: boom" > "$FAKES/lists-fail.bash"
drive main --built
exits "a bash listing that errors stops the tool" 2 "$rc" "$out"
check "and says which shell and what it said" "run-forms: bash could not list its own builtins and options: bash: compgen: boom" "$err"
is "and no form is built from the lists it did get" "" "$out"
lists
echo "zsh: bad substitution" > "$FAKES/lists-fail.zsh"
drive main --built
exits "a zsh listing that errors stops the tool" 2 "$rc" "$out"
check "and says which shell and what it said" "run-forms: zsh could not list its own builtins and options: zsh: bad substitution" "$err"
is "and no form is built from the lists it did get" "" "$out"
lists
printf 'source\neval\n---\ntime\n---\nerrexit\n---\n' > "$FAKES/lists.bash"
drive main --built
exits "a listing with one empty part stops the tool" 2 "$rc" "$out"
check "and says a list came back empty" "run-forms: a shell gave an empty list of builtins, reserved words or options, so the forms cannot be built from it" "$err"
is "and no form is built without that part" "" "$out"
lists
: > "$FAKES/lists.zsh"
drive main --built
exits "a listing that prints nothing stops the tool" 2 "$rc" "$out"
check "and says a list came back empty" "run-forms: a shell gave an empty list" "$err"
is "and no form is built from the other shell alone" "" "$out"

lists
LIST="$WORK/list.ts"
drive list "$LIST"
exits "a list is written from the forms built" 0 "$rc" "$err"
built="$out"
quiet=$((built - 2))
drive show "$LIST"
check "the list counts every stopped run, whether or not it ran the script" "stopped=2 rows=2 quiet=$quiet bash=3.2.57 zsh=5.9" "$out"
check "a row says which shell ran the form" '{"family": "word", "form": "zzrun bash tools/writes.sh", "bash": true, "zsh": true}' "$out"
check "and the folder it ran in where that is not the form's own" '{"family": "word", "form": "zzrun tools/writes.sh", "bash": false, "zsh": true, "in": "other"}' "$out"
drive main --same-forms "$LIST"
exits "a list that holds the forms built passes" 0 "$rc" "$out$err"
is "and says what it holds" "the list holds the $built forms built: 2 that run and $quiet that do not" "$out"

printf '5.10\n' > "$FAKES/version.zsh"
drive main --same-forms "$LIST"
exits "a shell whose version moved is unmeasured, neither a pass nor a drift" 3 "$rc" "$out$err"
is "and says which shell moved, from what to what" "UNMEASURED: zsh is 5.10 here and was 5.9 when the list was measured" "$out"
printf '4.0\n' > "$FAKES/version.bash"
drive main --same-forms "$LIST"
exits "both shells moved is unmeasured" 3 "$rc" "$out$err"
is "and names both" "UNMEASURED: bash is 4.0 here and was 3.2.57 when the list was measured; zsh is 5.10 here and was 5.9 when the list was measured" "$out"

lists
printf 'source\neval\nzzmore\n---\ntime\n---\nerrexit\n---\nextglob\n' > "$FAKES/lists.bash"
drive main --same-forms "$LIST"
exits "a shell that lists one more word fails the list" 1 "$rc" "$out$err"
check "with the count that moved" "the list no longer holds the forms this tool builds: 0 listed forms are no longer built, and $((quiet + 19)) built forms are not listed as running where the list counts $quiet." "$out"
check "and the command that measures again" "Measure again: python3 tools/run-forms.py --write payload/mods/mod-kit/tests/run-forms.ts" "$out"

lists
printf 'source\nnoglob\n---\nzztwo\nzzrun\n---\nerrexit\n' > "$FAKES/lists.zsh"
drive main --same-forms "$LIST"
exits "a different word at the same count fails the list by its digest" 1 "$rc" "$out$err"
check "with both counts equal" "0 listed forms are no longer built, and $quiet built forms are not listed as running where the list counts $quiet." "$out"

lists
printf 'source\nnoglob\n---\nzzone\nzzwas\n---\nerrexit\n' > "$FAKES/lists.zsh"
drive main --same-forms "$LIST"
exits "a listed form no shell builds any more fails the list" 1 "$rc" "$out$err"
check "and counts the listed forms that went" "2 listed forms are no longer built" "$out"

lists
sed 1d "$LIST" > "$WORK/headless.ts"
drive main --same-forms "$WORK/headless.ts"
exits "a file this tool did not write stops the tool" 2 "$rc" "$out"
check "and says why it is not one" "run-forms: $WORK/headless.ts does not open with the line \`export default\`, so it is not a list this tool wrote" "$err"

PLATFORM_AS=linux drive main --built
exits "off macOS the tool refuses" 2 "$rc" "$out"
check "and says where it is" "run-forms: the list is measured on macOS, whose bash and zsh the Macs run; this is linux" "$err"
is "and builds nothing" "" "$out"

drive fence
is "a sandbox that refuses the write outside and allows the one inside holds the fence" "held" "$out"
SANDBOX_AS="$FAKES/sandbox-open" drive fence
is "a sandbox that lets the write outside land does not" "not held" "$out"
SANDBOX_AS="$FAKES/sandbox-shut" drive fence
is "a sandbox that runs nothing does not" "not held" "$out"

fresh
SANDBOX_AS="$FAKES/sandbox-open" drive main --measure run
exits "an unfenced folder stops the tool" 2 "$rc" "$out"
check "and says the fence did not hold" "run-forms: the throwaway folder is not fenced: a write outside $WORK/tmp/run-forms." "$err"
check "under the sandbox it was given" "was not refused under $FAKES/sandbox-open, so no form is run" "$err"
is "and no form was run" "0" "$(calls .)"
is "and its throwaway folders are gone" "0" "$(left_in_tmp)"
SANDBOX_AS="$FAKES/absent" drive main --measure run
exits "a missing sandbox program stops the tool" 2 "$rc" "$out"
check "and says the fence did not hold" "was not refused under $FAKES/absent, so no form is run" "$err"
is "and no form was run" "0" "$(calls .)"
SANDBOX_AS="$FAKES/sandbox-open" drive main --write "$WORK/unfenced.ts" --all "$WORK/unfenced.jsonl"
exits "an unfenced folder stops a whole measurement" 2 "$rc" "$out"
is "and no form was run" "0" "$(calls .)"
is "and no list is written" "absent" "$([ -e "$WORK/unfenced.ts" ] || [ -e "$WORK/unfenced.jsonl" ] && echo present || echo absent)"

fresh
drive stopped bash hang
is "a run past its limit is recorded as stopped, and its folder removed" '{"ran": false, "in": null, "hung": true} left: []' "$out"
stopped_is "and the run itself is stopped" "$FAKES/pid.c1-bash"
fresh
drive stopped zsh run-then-hang
is "a run stopped after it ran the script is recorded as both" '{"ran": true, "in": ".", "hung": true} left: []' "$out"
stopped_is "and the run itself is stopped" "$FAKES/pid.c1-zsh"
fresh
drive stopped bash leave
is "a run that ends and leaves a program running is recorded as stopped" '{"ran": false, "in": null, "hung": true} left: []' "$out"
stopped_is "and the program it left is stopped with it" "$FAKES/pid.c1-bash"

fresh
drive ran bash run
is "a run that ends inside its limit is not recorded as stopped" '{"ran": true, "in": ".", "hung": false} left: []' "$out"
drive ran zsh run-elsewhere
is "and records the folder the script ran in" '{"ran": true, "in": "other", "hung": false} left: []' "$out"
drive ran bash other
is "and a form that never runs the script is recorded as not run" '{"ran": false, "in": null, "hung": false} left: []' "$out"

drive again hang run-then-hang run
exits "every form is measured in each shell" 0 "$rc" "$err"
check "a stopped run that had not run the script is measured once more alone, at the slow limit" "call 0-again bash hang 9.5" "$out"
check "in each shell" "call 0-again zsh hang 9.5" "$out"
is "and no other run is" "2" "$(printf '%s\n' "$out" | grep -c -- '-again')"
check "the second measurement is the one kept" 'result hang bash {"ran": true, "in": ".", "hung": false}' "$out"
check "and stays stopped where it was stopped again" 'result hang zsh {"ran": false, "in": null, "hung": true}' "$out"
check "a run stopped after it ran the script keeps its one measurement" 'result run-then-hang zsh {"ran": true, "in": ".", "hung": true}' "$out"
check "the first pass runs at the limit" "call 2 bash run 1.5" "$out"

fresh
drive clocked --measure run --measure other
exits "asked forms are measured behind a fence that holds" 0 "$rc" "$err"
check "a form that runs the script" '{"form": "run", "bash": {"ran": true, "in": ".", "hung": false}, "zsh": {"ran": true, "in": ".", "hung": false}}' "$out"
check "and one that does not" '{"form": "other", "bash": {"ran": false, "in": null, "hung": false}, "zsh": {"ran": false, "in": null, "hung": false}}' "$out"
is "each form once in each shell" "4" "$(calls .)"

fresh
drive clocked --measure hang
exits "a form that never ends does not hold the tool" 0 "$rc" "$err"
is "and is printed as stopped in both shells" '{"form": "hang", "bash": {"ran": false, "in": null, "hung": true}, "zsh": {"ran": false, "in": null, "hung": true}}' "$out"
is "each run said it had started, in each shell, the first time and once more" "pid.c0-again-bash pid.c0-again-zsh pid.c0-bash pid.c0-zsh" "$(started)"
stopped_is "and its first run in bash is stopped" "$FAKES/pid.c0-bash"
stopped_is "and its first run in zsh is stopped" "$FAKES/pid.c0-zsh"
stopped_is "and its second run in bash is stopped" "$FAKES/pid.c0-again-bash"
stopped_is "and its second run in zsh is stopped" "$FAKES/pid.c0-again-zsh"

fresh
drive_within 60 main --measure hang-for-long --limit 1 --slow-limit 1
exits "the tool's own clock stops a form that never ends, inside the 60 seconds this row gives the tool" 0 "$rc" "$out$err"
is "and it is printed as stopped in both shells" '{"form": "hang-for-long", "bash": {"ran": false, "in": null, "hung": true}, "zsh": {"ran": false, "in": null, "hung": true}}' "$out"
is "and the tool leaves no throwaway folder behind" "0" "$(left_in_tmp)"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
