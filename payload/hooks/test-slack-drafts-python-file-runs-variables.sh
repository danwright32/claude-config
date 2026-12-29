#!/usr/bin/env bash
# send-gate: scans hooks/lib/py-file-runs.py
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/slack-drafts-gate-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/slack-drafts-gate-harness.sh is missing, so there is no gate to run and no world to run it in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

payload() {
  python3 -c '
import json, sys
tool, inp, cwd = sys.argv[1], json.loads(sys.argv[2]), sys.argv[3]
print(json.dumps({"session_id": "f6017250-8f33-47ac-bbb2-b82a7c319d0d",
                  "transcript_path": "/tmp/transcript.jsonl", "cwd": cwd,
                  "permission_mode": "auto", "hook_event_name": "PreToolUse", "tool_name": tool,
                  "tool_input": inp, "tool_use_id": "toolu_01X4Qw7JnfYswF7UVX94Z4Sy"}))
' "$1" "$2" "${3:-$T}"
}
bash_input() { python3 -c 'import json, sys; print(json.dumps({"command": sys.argv[1], "description": "d"}))' "$1"; }

RC=0; OUT=""; ERR=""
run_raw() {
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  OUT="$(printf '%s' "$1" | bash "$HOOK" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
run_tool() { run_raw "$(payload "$1" "$2")"; }
run_bash() { run_raw "$(payload Bash "$(bash_input "$1")")"; }

refused() { if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
allowed() { if [ "$RC" -eq 0 ] && [ -z "$(printf '%s%s' "$OUT" "$ERR" | tr -d '[:space:]')" ]; then check "$1" ok
            else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
says() { case "$ERR" in *"$2"*) check "$1" ok ;; *) check "$1" "stderr did not say '$2': ${ERR:0:400}" ;; esac; }
read_refused() {
  refused "$1"
  case "$ERR" in
    *"could not judge"*|*Traceback*) check "$1 (judged, not a crash)" "the gate crashed: ${ERR:0:300}" ;;
    *) check "$1 (judged, not a crash)" ok ;;
  esac
}
run_at() { run_raw "$(payload Bash "$(bash_input "$1")" "$2")"; }

sdg_python_runs_files

h_run() { run_at "$1" "${2:-$H}"; }
h_pair() {
  h_run "$2"
  read_refused "#3600 $1 is refused"
  h_run "$3"
  allowed "#3600 $1, where nothing it runs posts, passes"
}

echo "slack drafts only: a file PYTHONSTARTUP names and a module PYTHONWARNINGS loads (claude-config#3600)"

h_pair "a file PYTHONSTARTUP names, before python3 -i" "PYTHONSTARTUP=startup3600.py python3 -i" "PYTHONSTARTUP=calmstart3600.py python3 -i"
h_run "PYTHONSTARTUP=startup3600.py python3 -i"
says "#3600 and the refusal names the variable" "PYTHONSTARTUP"
h_pair "the same with a quiet file fed on the input" "PYTHONSTARTUP=startup3600.py python3 -i < quiet.py" "PYTHONSTARTUP=calmstart3600.py python3 -i < quiet.py"
h_pair "the same behind env" "env PYTHONSTARTUP=startup3600.py python3 -i" "env PYTHONSTARTUP=calmstart3600.py python3 -i"
h_pair "the same exported first" "export PYTHONSTARTUP=startup3600.py; python3 -i" "export PYTHONSTARTUP=calmstart3600.py; python3 -i"
h_run "PYTHONSTARTUP=\"\$X3600\" python3 -i"
read_refused "#3600 a PYTHONSTARTUP value the gate cannot work out is refused as unread"
says "#3600 and that refusal says the gate could not check it" "could not check"
says "#3600 and says when python3 runs the file, a terminal included" "run the file it names when it starts an interactive session (given -i, or on a terminal)"
h_run "PYTHONSTARTUP=startup3600.py python3 quiet.py"
says "#3600 a PYTHONSTARTUP file in front of a script names the file as one an interactive session runs first" "which PYTHONSTARTUP has python3 run first when it starts an interactive session,"

h_pair "PYTHONWARNINGS naming a class in a module that posts" "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 quiet.py" "PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud python3 quiet.py"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 quiet.py"
says "#3600 and the refusal names the variable" "PYTHONWARNINGS"
says "#3600 and the module" "warnmod"
h_pair "that value before code given by -c" "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 -c 'pass'" "PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud python3 -c 'pass'"
h_pair "that value before a module given by -m" "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 -m quietmod" "PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud python3 -m quietmod"
h_pair "the second filter of a list" "PYTHONPATH=onpath PYTHONWARNINGS=ignore,error::warnmod.Loud python3 quiet.py" "PYTHONPATH=onpath PYTHONWARNINGS=ignore,error::calmwarn.Loud python3 quiet.py"
h_pair "a filter in quotes with spaces around its fields" "PYTHONPATH=onpath PYTHONWARNINGS=' error :: warnmod.Loud ' python3 quiet.py" "PYTHONPATH=onpath PYTHONWARNINGS=' error :: calmwarn.Loud ' python3 quiet.py"
h_pair "the variable given by env" "env PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 quiet.py" "env PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud python3 quiet.py"
h_pair "the variable exported first" "export PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud; python3 quiet.py" "export PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud; python3 quiet.py"
h_pair "the variable assigned, then exported" "PYTHONPATH=onpath; PYTHONWARNINGS=error::warnmod.Loud; export PYTHONPATH PYTHONWARNINGS; python3 quiet.py" "PYTHONPATH=onpath; PYTHONWARNINGS=error::calmwarn.Loud; export PYTHONPATH PYTHONWARNINGS; python3 quiet.py"
h_pair "the variable exported before the PYTHONPATH that finds the module" "export PYTHONWARNINGS=error::warnmod.Loud; PYTHONPATH=onpath python3 quiet.py" "export PYTHONWARNINGS=error::calmwarn.Loud; PYTHONPATH=onpath python3 quiet.py"
h_pair "the variable before a shell's -c string" "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud bash -c 'python3 quiet.py'" "PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud bash -c 'python3 quiet.py'"
h_pair "the variable before a shell script on disk" "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud bash runpy3600.sh" "PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud bash runpy3600.sh"
h_pair "a module in the folder PYTHONPATH names as ." "PYTHONPATH=. PYTHONWARNINGS=error::herewarn.Loud python3 quiet.py" "PYTHONPATH=. PYTHONWARNINGS=error::herecalm.Loud python3 quiet.py"
h_run "PYTHONWARNINGS=ignore python3 quiet.py"
allowed "#3600 a PYTHONWARNINGS value naming no class passes"
h_run "PYTHONWARNINGS=error::DeprecationWarning python3 quiet.py"
allowed "#3600 a PYTHONWARNINGS value naming a built in warning passes"
h_run "PYTHONWARNINGS=ignore::nosuchmodule3600.Loud python3 quiet.py"
allowed "#3600 a PYTHONWARNINGS value naming a class in a module found nowhere passes"
h_run "PYTHONWARNINGS=\"\$X3600\" python3 quiet.py"
read_refused "#3600 a PYTHONWARNINGS value the gate cannot work out is refused as unread"
says "#3600 and that refusal says the gate could not check it" "could not check"

h_pair "PYTHONWARNINGS in front of pip3" "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud pip3 --version" "PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud pip3 --version"
h_pair "PYTHONWARNINGS in front of pydoc3" "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud pydoc3 json" "PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud pydoc3 json"
h_pair "PYTHONWARNINGS in front of tox" "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud tox" "PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud tox"
h_pair "PYTHONWARNINGS in front of mypy" "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud mypy" "PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud mypy"
h_pair "PYTHONWARNINGS in front of make" "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud make test" "PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud make test"
h_pair "PYTHONWARNINGS in front of a console script" "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud mytool3600 go" "PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud mytool3600 go"
h_pair "PYTHONWARNINGS exported before pip3" "export PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud; pip3 --version" "export PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud; pip3 --version"
h_pair "PYTHONWARNINGS exported before pydoc3" "export PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud; pydoc3 json" "export PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud; pydoc3 json"
h_pair "PYTHONWARNINGS exported before tox" "export PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud; tox" "export PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud; tox"
h_pair "PYTHONWARNINGS exported before mypy" "export PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud; mypy" "export PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud; mypy"
h_pair "PYTHONWARNINGS exported before make" "export PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud; make test" "export PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud; make test"
h_pair "PYTHONWARNINGS exported before a console script" "export PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud; mytool3600 go" "export PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud; mytool3600 go"
h_pair "PYTHONSTARTUP naming a file with no extension, in front of a console script" "PYTHONSTARTUP=startnoext3600 mytool3600 go" "PYTHONSTARTUP=calmnoext3600 mytool3600 go"
h_pair "that PYTHONSTARTUP exported before a console script" "export PYTHONSTARTUP=startnoext3600; mytool3600 go" "export PYTHONSTARTUP=calmnoext3600; mytool3600 go"

h_pair "PYTHONWARNINGS added to with += in front of python3" "PYTHONPATH=onpath PYTHONWARNINGS+=error::warnmod.Loud python3 quiet.py" "PYTHONPATH=onpath PYTHONWARNINGS+=error::calmwarn.Loud python3 quiet.py"
h_pair "that += exported first" "export PYTHONPATH=onpath PYTHONWARNINGS+=,error::warnmod.Loud; python3 quiet.py" "export PYTHONPATH=onpath PYTHONWARNINGS+=,error::calmwarn.Loud; python3 quiet.py"
h_pair "that += as an assignment, then exported" "PYTHONPATH=onpath; PYTHONWARNINGS+=error::warnmod.Loud; export PYTHONPATH PYTHONWARNINGS; python3 quiet.py" "PYTHONPATH=onpath; PYTHONWARNINGS+=error::calmwarn.Loud; export PYTHONPATH PYTHONWARNINGS; python3 quiet.py"
h_pair "that += before a shell's -c string" "PYTHONPATH=onpath PYTHONWARNINGS+=error::warnmod.Loud bash -c 'python3 quiet.py'" "PYTHONPATH=onpath PYTHONWARNINGS+=error::calmwarn.Loud bash -c 'python3 quiet.py'"
h_pair "that += in front of a console script" "PYTHONPATH=onpath PYTHONWARNINGS+=error::warnmod.Loud mytool3600 go" "PYTHONPATH=onpath PYTHONWARNINGS+=error::calmwarn.Loud mytool3600 go"
h_pair "PYTHONWARNINGS after a word that adds to another variable" "X3600+=1 PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 quiet.py" "X3600+=1 PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud python3 quiet.py"
h_pair "PYTHONPATH added to with +=, before PYTHONWARNINGS" "PYTHONPATH+=:onpath PYTHONWARNINGS=error::warnmod.Loud python3 quiet.py" "PYTHONPATH+=:onpath PYTHONWARNINGS=error::calmwarn.Loud python3 quiet.py"
h_pair "PYTHONSTARTUP added to with +=" "PYTHONSTARTUP+=startup3600.py python3 -i" "PYTHONSTARTUP+=calmstart3600.py python3 -i"

h_run "PYTHONSTARTUP=startup3600.py python3 -i"
says "#3600 a file PYTHONSTARTUP names before python3 -i, which runs it, is refused as a post" "REFUSED: this command posts"
h_run "PYTHONSTARTUP=startup3600.py python3 quiet.py"
read_refused "#3600 a file PYTHONSTARTUP names before python3 given a script stays refused"
says "#3600 and that refusal says the check could not be made, since python3 runs no startup file there" "could not check"
says "#3600 and says when python3 runs that file" "only where it starts as an interactive session with nothing else to run (given -i, or on a terminal)"
says "#3600 and says what the gate does not check" "does not check whether anything this command starts is a python3 started that way"

h_run "PYTHONSTARTUP=startup3600.py python3 -i -"
says "#3600 a file PYTHONSTARTUP names before python3 -i and a lone dash is refused as a post" "REFUSED: this command posts"
h_run "PYTHONSTARTUP=calmstart3600.py python3 -i -"
allowed "#3600 the same where the startup file posts nothing passes"
h_run "export PYTHONSTARTUP=startup3600.py; python3 -i"
read_refused "#3600 a PYTHONSTARTUP file exported before python3 -i stays refused"
says "#3600 and that refusal says the gate does not look at what later commands start" "sets the variable for the commands after it, and the gate does not look at what they start"
h_run "export PYTHONSTARTUP=calmstart3600.py; python3 -i"
allowed "#3600 the same export where the startup file posts nothing passes"
h_run "PYTHONSTARTUP=startup3600.py python3 -i quiet.py"
says "#3600 the same before python3 given -i and a script says the check could not be made" "could not check"
h_run "PYTHONSTARTUP=startnoext3600 mytool3600 go"
says "#3600 the same in front of a console script says the check could not be made" "could not check"
h_run "PYTHONPATH=. PYTHONWARNINGS=error::herewarn.Loud python3 quiet.py"
says "#3600 a PYTHONWARNINGS module in a folder PYTHONPATH names is refused as a post" "REFUSED: this command posts"
h_run "PYTHONWARNINGS=error::herewarn.Loud python3 quiet.py"
read_refused "#3600 a PYTHONWARNINGS module found only in the folder the command runs in stays refused"
says "#3600 and that refusal says the check could not be made, since python3 does not look there" "could not check"
says "#3600 and says where python3 looks" "never in the folder the command runs in"
h_run "PYTHONWARNINGS=error::herecalm.Loud python3 quiet.py"
allowed "#3600 the same where that module posts nothing passes"

h_run "PYTHONPATH=onpath: PYTHONWARNINGS=error::herewarn.Loud python3 quiet.py"
says "#3600 a PYTHONWARNINGS module beside the command, with an empty entry last in PYTHONPATH, is refused as a post" "REFUSED: this command posts"
h_run "PYTHONPATH=:onpath PYTHONWARNINGS=error::herewarn.Loud python3 quiet.py"
says "#3600 the same with the empty entry first is refused as a post" "REFUSED: this command posts"
h_run "export PYTHONPATH=onpath:; PYTHONWARNINGS=error::herewarn.Loud python3 quiet.py"
says "#3600 the same with that PYTHONPATH exported first is refused as a post" "REFUSED: this command posts"
h_run "PYTHONPATH=onpath: PYTHONWARNINGS=error::herecalm.Loud python3 quiet.py"
allowed "#3600 the same where the module beside the command posts nothing passes"
h_run "PYTHONPATH= PYTHONWARNINGS=error::herewarn.Loud python3 quiet.py"
says "#3600 an empty PYTHONPATH names no folder, so that module says the check could not be made" "REFUSED: the gate could not check"

h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud git status"
read_refused "#3600 a PYTHONWARNINGS module that posts, in front of a program the gate did not see start python3, stays refused"
says "#3600 and that refusal says the check could not be made" "REFUSED: the gate could not check"
says "#3600 and says the gate saw no python3 started" "the gate did not see this command start one"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud make test"
says "#3600 the same in front of make says the check could not be made" "REFUSED: the gate could not check"
h_run "export PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud; pip3 --version"
says "#3600 the same exported before pip3 says the check could not be made" "REFUSED: the gate could not check"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud bash -c 'python3 quiet.py'"
says "#3600 the same in front of a shell whose -c string runs python3 is refused as a post" "REFUSED: this command posts"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud bash runpy3600.sh"
says "#3600 the same in front of a script on disk that runs python3 is refused as a post" "REFUSED: this command posts"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud env python3 quiet.py"
says "#3600 the same in front of env python3 is refused as a post" "REFUSED: this command posts"
h_run "export PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud; python3 quiet.py"
says "#3600 the same exported before python3 is refused as a post" "REFUSED: this command posts"

h_run "export PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud; pytest; python3 quiet.py"
says "#3600 the same exported before another program and then python3 is refused as a post" "REFUSED: this command posts"
h_run "set -a; PYTHONPATH=onpath; PYTHONWARNINGS=error::warnmod.Loud; set +a; python3 quiet.py"
says "#3600 the same set under set -a before python3 is refused as a post" "REFUSED: this command posts"
h_run "python3 quiet.py; export PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud; pip3 --version"
says "#3600 a python3 started before the export is not one that imports the module" "the gate did not see this command start one"

h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud echo python3"
says "#3600 the same in front of an echo of the word python3 says the gate saw no python3 started" "the gate did not see this command start one"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud git commit -m 'use python3 here'"
says "#3600 the same in front of a commit message that names python3 says the gate saw no python3 started" "the gate did not see this command start one"

LISTED="PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud ls /usr/bin/python3"
h_run "$LISTED"
says "#3600 the same in front of a listing of python3's path says the gate saw no python3 started" "the gate did not see this command start one"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud cat docs/python.md"
says "#3600 the same in front of a file named python.md says the gate saw no python3 started" "the gate did not see this command start one"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud sudo -n python3 quiet.py"
says "#3600 the same in front of sudo and its option before python3 is refused as a post" "REFUSED: this command posts"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud xargs python3 quiet.py"
says "#3600 the same in front of xargs python3 is refused as a post" "REFUSED: this command posts"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud /usr/bin/python3 quiet.py"
says "#3600 the same in front of python3 run by its path is refused as a post" "REFUSED: this command posts"

h_run ">/dev/null PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 quiet.py"
says "#3600 the same behind a redirection written first is refused as a post" "REFUSED: this command posts"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud >/dev/null python3 quiet.py"
says "#3600 the same with a redirection between the assignments and python3 is refused as a post" "REFUSED: this command posts"
h_run "env -u FOO3600 PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 quiet.py"
says "#3600 the same given by env after an option that takes a value is refused as a post" "REFUSED: this command posts"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud sudo -u me python3 quiet.py"
says "#3600 the same in front of sudo and an option that takes a value is refused as a post" "REFUSED: this command posts"
h_run ">/dev/null PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud python3 quiet.py"
allowed "#3600 a quiet PYTHONWARNINGS module behind a redirection written first passes"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud sudo -u me python3 quiet.py"
allowed "#3600 a quiet PYTHONWARNINGS module in front of sudo and an option that takes a value passes"

h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud pip3 --version; python3 --version"
says "#3600 a module set in front of pip3 alone, with a python3 later on the line, says the gate saw no python3 started" "the gate did not see this command start one"

h_run "git status; python3 quiet.py; export PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud; git status"
read_refused "#3600 a module exported after a python3, in front of a command also written before that python3, stays refused"
says "#3600 and says the gate saw no python3 started" "the gate did not see this command start one"

h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 -E quiet.py"
says "#3600 a PYTHONWARNINGS module that posts in front of python3 -E says the check could not be made" "REFUSED: the gate could not check"
says "#3600 and names the option that has python3 ignore the variable" "given -E"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 -BI quiet.py"
says "#3600 the same in front of python3 given -I in a run of letters says the check could not be made" "REFUSED: the gate could not check"
h_run "PYTHONSTARTUP=startup3600.py python3 -E -i -"
says "#3600 a PYTHONSTARTUP file in front of python3 -E -i says the check could not be made" "REFUSED: the gate could not check"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 -W E quiet.py"
says "#3600 the letter E as the value of -W is no -E, and the refusal claims the post" "REFUSED: this command posts"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 quiet.py -E"
says "#3600 the word -E after the script is the script's argument, and the refusal claims the post" "REFUSED: this command posts"

h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 -W -E quiet.py"
says "#3600 the word -E after a bare -W is that option's value, and the refusal claims the post" "REFUSED: this command posts"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 -X -I quiet.py"
says "#3600 the word -I after a bare -X is that option's value, and the refusal claims the post" "REFUSED: this command posts"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 -BW -E quiet.py"
says "#3600 the same where -W ends a run of letters, and the refusal claims the post" "REFUSED: this command posts"
h_run "PYTHONSTARTUP=startup3600.py python3 -W -E -i"
says "#3600 a PYTHONSTARTUP file in front of python3 -W -E -i, which reads the variable, is refused as a post" "REFUSED: this command posts"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 -W -E -E quiet.py"
says "#3600 a real -E after a bare -W and its value still says the check could not be made" "REFUSED: the gate could not check"
says "#3600 and names the option" "given -E"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 -Wignore -E quiet.py"
says "#3600 a real -E after a -W with its value glued on still says the check could not be made" "REFUSED: the gate could not check"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 -W 2>/dev/null -E quiet.py"
says "#3600 a redirection between a bare -W and the word -E leaves -E that option's value, and the refusal claims the post" "REFUSED: this command posts"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 -W"
read_refused "#3600 a bare -W with no word after it, in front of a module that posts, is refused"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud python3 -W -E quiet.py"
allowed "#3600 a quiet PYTHONWARNINGS module in front of python3 -W -E passes"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud python3 -E quiet.py"
allowed "#3600 a quiet PYTHONWARNINGS module in front of python3 -E passes"

h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud make micropython"
says "#3600 the same in front of a command that names micropython says the gate saw no python3 started" "the gate did not see this command start one"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud make pythonic"
says "#3600 the same in front of a command that names pythonic says the gate saw no python3 started" "the gate did not see this command start one"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud make python-build"
says "#3600 the same in front of a command that names python-build says the gate saw no python3 started" "the gate did not see this command start one"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud ls my-python docs.python"
says "#3600 the same in front of words that end in python says the gate saw no python3 started" "the gate did not see this command start one"

PYTHONPATH="$H/onpath:" h_run "PYTHONWARNINGS=error::herewarn.Loud python3 quiet.py"
says "#3600 a PYTHONWARNINGS module beside the command, with an empty entry in the session's own PYTHONPATH, is refused as a post" "REFUSED: this command posts"
PYTHONPATH="$H/onpath" h_run "PYTHONWARNINGS=error::herewarn.Loud python3 quiet.py"
says "#3600 the same with no empty entry in the session's own PYTHONPATH says the check could not be made" "REFUSED: the gate could not check"
PYTHONPATH="$H/onpath:" h_run "PYTHONWARNINGS=error::herecalm.Loud python3 quiet.py"
allowed "#3600 the same empty entry where the module beside the command posts nothing passes"

printf '%s\n' 'import nosuchmodule3600' 'class Loud(Warning): pass' > "$H/onpath/gonewarn3600.py"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::gonewarn3600.Loud pip3 --version"
allowed "#3600 a PYTHONWARNINGS module the gate cannot follow, in front of a program that is not python3, passes"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::gonewarn3600.Loud python3 quiet.py"
read_refused "#3600 the same module in front of python3 is refused as unread"
says "#3600 and that refusal says the gate could not check it" "REFUSED: the gate could not check"

h_pair "a -W module found through a PYTHONPATH the command adds to with +=" "PYTHONPATH+=:onpath python3 -W error::warnmod.Loud quiet.py" "PYTHONPATH+=:onpath python3 -W error::calmwarn.Loud quiet.py"
h_run "PYTHONPATH+=:onpath python3 -W error::warnmod.Loud quiet.py"
says "#3600 and that refusal claims the post" "REFUSED: this command posts"

h_pair "a PYTHONWARNINGS module found through a PYTHONPATH exported earlier and added to with +=, in front of pip3" "export PYTHONPATH=on; PYTHONPATH+=path PYTHONWARNINGS=error::warnmod.Loud pip3 --version" "export PYTHONPATH=on; PYTHONPATH+=path PYTHONWARNINGS=error::calmwarn.Loud pip3 --version"
h_run "export PYTHONPATH=on; PYTHONPATH+=path PYTHONWARNINGS=error::warnmod.Loud pip3 --version"
says "#3600 and that refusal says the gate saw no python3 started" "the gate did not see this command start one"
h_run "export PYTHONPATH=on; PYTHONPATH+=path PYTHONWARNINGS=error::warnmod.Loud python3 quiet.py"
says "#3600 the same in front of python3 is refused as a post" "REFUSED: this command posts"
h_run "PYTHONPATH=on; export PYTHONPATH; PYTHONPATH+=path PYTHONWARNINGS=error::warnmod.Loud python3 quiet.py"
says "#3600 the same after a plain assignment that is then exported is refused as a post" "REFUSED: this command posts"
h_pair "the same after a plain assignment never exported, in front of pip3" "PYTHONPATH=on; PYTHONPATH+=path PYTHONWARNINGS=error::warnmod.Loud pip3 --version" "PYTHONPATH=on; PYTHONPATH+=path PYTHONWARNINGS=error::calmwarn.Loud pip3 --version"
h_run "export PYTHONPATH=onpath; PYTHONPATH+=:nowhere3600 PYTHONWARNINGS=error::warnmod.Loud python3 quiet.py"
says "#3600 a second folder added with += after the export that finds the module is refused as a post" "REFUSED: this command posts"

h_pair "a PYTHONWARNINGS module found through a PYTHONPATH the command sets and then adds to with +=, in front of pip3" "PYTHONPATH=on PYTHONPATH+=path PYTHONWARNINGS=error::warnmod.Loud pip3 --version" "PYTHONPATH=on PYTHONPATH+=path PYTHONWARNINGS=error::calmwarn.Loud pip3 --version"
h_run "PYTHONPATH=on PYTHONPATH+=path PYTHONWARNINGS=error::warnmod.Loud python3 quiet.py"
says "#3600 the same in front of python3 is refused as a post" "REFUSED: this command posts"

h_run "export PYTHONPATH=on; PYTHONPATH+=path PYTHONWARNINGS=error::calmwarn.Loud python3 quiet.py"
read_refused "#3600 the quiet twin in front of python3 stays refused, as it was"
h_run "PYTHONPATH=on; export PYTHONPATH; PYTHONPATH+=path PYTHONWARNINGS=error::calmwarn.Loud python3 quiet.py"
read_refused "#3600 the quiet twin after a plain assignment that is then exported stays refused, as it was"
h_run "export PYTHONPATH=onpath; PYTHONPATH+=:nowhere3600 PYTHONWARNINGS=error::calmwarn.Loud python3 quiet.py"
read_refused "#3600 the quiet twin with a second folder added stays refused, as it was"
h_run "export PYTHONPATH=on; PYTHONPATH+=path python3 -W error::calmwarn.Loud quiet.py"
read_refused "#3600 a quiet -W module behind that export and += stays refused, as it was"
h_run "export PYTHONPATH=on; PYTHONPATH+=path python3 -c 'import calmwarn'"
read_refused "#3600 quiet code importing a module behind that export and += stays refused, as it was"

echo
sdg_harness_result
