#!/usr/bin/env bash
# Tests for inline Python that runs a file it names in its own text (claude-config#3397). The rule
# is in lib/py-file-runs.py. Kept apart from test-slack-drafts-only-gate.sh as
# test-slack-drafts-unknown-program.sh is, so that suite does not grow past its wall clock; the
# helpers below are copied from that one as they are, so a case here is driven the same way: a hook
# payload piped into slack-drafts-only-gate.sh, exit 0 allowed and 2 refused, the reason on stderr.
# Nothing a case names is ever run: the files that name a Slack address are only ever read by the
# gate, and no command here is handed to a shell or to python3.
#
# Measured on main at a3ffbde735 on 2026-11-20, and again on this change's base (603a5d40c8) before
# it was made: `python3 posts.py` was refused, while `python3 -c "import runpy;
# runpy.run_path('./posts.py')"` and `python3 -c "exec(open('./posts.py').read())"` passed, with the
# path written out or through the outer shell's variable. Only the modules that code imports and the
# files in the words after it were read, so a file the code names in its own text never was. What
# is held:
#   * each measured form is refused, and so is every other way code given to python3 has to run a
#     file or a module it names: compile then exec, eval of read text, a with block, a helper shaped
#     like execfile, pathlib, io.open and codecs.open, importlib's loaders, a path joined, added,
#     formatted or behind os.chdir, a program started on the file (subprocess, os.system, os.popen,
#     os.exec*), and a module run by its name (runpy.run_module, importlib.import_module,
#     __import__), given by -c or fed in a heredoc;
#   * each has a twin that differs only in whether the file posts, and the twin passes;
#   * a path the gate cannot work out is refused as unread where it is typed, and left as it was in
#     a script on disk; a file handed in the words after the code is read by those words, as before;
#   * code that only reads a file as data, and can run nothing, is not read as running it; where the
#     code can run code the two cannot be told apart, and the file is read as one it may run;
#   * a folder holding __main__.py named in the code is read as that file, code written out and fed
#     on the input (a here string, echo into a pipe) is read as code given by -c is, and a file run
#     that is not text, and code this python3 cannot parse that names a way to run a file (the
#     shell filling part of it in or not), are each refused as unread where typed;
#   * an error inside the reading refuses the call (seen to fail against a copy of the library that
#     swallowed the error, on 2026-11-22);
#   * a judgement kept in the cache does not outlive the file it read;
#   * a call that runs the file at a path, handed an archive with text in front of it, a path under
#     an archive, or a folder whose __main__ is compiled or a package, is refused as unread where
#     typed (claude-config#3441; the cases and what was measured are at the end);
#   * python3 handed a folder as its own script, or a script handed one, is judged by the
#     __main__.py the folder runs, and python3 handed an archive, a path under one, or a folder
#     whose __main__ is not text, is refused as unread where typed (claude-config#3441);
#   * what python3 given -i is fed on its input, the module a PYTHONWARNINGS value names, the file
#     PYTHONSTARTUP names, and a file whose name starts with a dash where the program reads no
#     more options (after --, a lone dash or the script, for a shell and every interpreter), are
#     each read, and so is the input of node given -i and of perl given -d (claude-config#3600;
#     the cases and what was measured are at the end).
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/slack-drafts-only-gate.sh"
unset SLACK_GATE_UNWORKED_PATHS

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)" | sed '2,$s/^/  /'; fi; }

if [ ! -f "$HOOK" ]; then
  echo "FAIL: there is no slack-drafts-only-gate.sh beside this suite at $DIR, so no Slack send is refused."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

T="$(mktemp -d "${TMPDIR:-/tmp}/slack-gate.XXXXXXXX")" || exit 1
case "${T%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$T'" >&2; exit 2 ;; esac
trap 'rm -rf "$T"' EXIT
# Every case runs with a judgement cache of its own, never this Mac's (claude-config#2918).
export SLACK_GATE_CACHE_DIR="$T/gate-cache"
unset SLACK_GATE_CACHE_TRACE

# payload <tool name> <tool_input JSON> [cwd]: one PreToolUse payload in the measured shape.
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
run_raw() { # run_raw <stdin text>
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  OUT="$(printf '%s' "$1" | bash "$HOOK" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
run_at() { run_raw "$(payload Bash "$(bash_input "$1")" "$2")"; } # run_at <command> <cwd>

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
POST="curl -s -X POST -d text=hi https://slack.com/api/chat.postMessage"

# A file that posts beside a twin that does not, in each shape a case runs one by: a Python file, one
# in a folder, a package's __main__.py, a file with no extension, a shell script, a script with no
# extension whose one command runs the shell script, an expression in a text file, and a data file.
IP="$T/g3397"
mkdir -p "$IP/sub" "$IP/pkg" "$IP/qpkg" "$IP/later"
printf '%s\n' 'import urllib.request' 'urllib.request.urlopen("https://slack.com/api/chat.postMessage", data=b"x")' > "$IP/posts.py"
printf '%s\n' 'print(1)' > "$IP/quiet.py"
cp "$IP/posts.py" "$IP/sub/deep.py"
cp "$IP/quiet.py" "$IP/sub/calm.py"
cp "$IP/posts.py" "$IP/pkg/__main__.py"
cp "$IP/quiet.py" "$IP/qpkg/__main__.py"
cp "$IP/posts.py" "$IP/noext"
cp "$IP/quiet.py" "$IP/qnoext"
printf '%s\n' "$POST" > "$IP/post.sh"
printf '%s\n' 'echo hi' > "$IP/calm.sh"
printf '%s\n' 'bash post.sh' > "$IP/shrun"
printf '%s\n' 'bash calm.sh' > "$IP/shcalm"
printf '%s\n' '__import__("urllib.request").request.urlopen("https://slack.com/api/chat.postMessage", data=b"x")' > "$IP/expr.txt"
printf '%s\n' '1 + 1' > "$IP/sum.txt"
printf '%s\n' '{"a": 1}' > "$IP/data.json"
printf '%s\n' '{"url": "https://slack.com/api/chat.postMessage"}' > "$IP/named.json"
ip_code() { run_at "python3 -c \"$1\"" "${2:-$IP}"; } # ip_code <Python quoting with ' only> [the folder it runs in]
ip_pair() { # ip_pair <what> <Python holding FILE> <a file that posts> <its twin that does not>
  ip_code "${2//FILE/$3}"
  read_refused "#3397 $1, of a file that posts, is refused"
  says "#3397 $1: the refusal names the file" "${3##*/}"
  ip_code "${2//FILE/$4}"
  allowed "#3397 $1, of a file that does not post, passes"
}

echo "slack drafts only: the fixture is judged as it was before the rule (claude-config#3397)"

run_at "python3 posts.py" "$IP"
read_refused "#3397 the control: python3 run on the file that posts is refused"
run_at "python3 quiet.py" "$IP"
allowed "#3397 the control: python3 run on its quiet twin passes"

echo "slack drafts only: the two measured forms, by a path written out and through the outer shell's variable (claude-config#3397)"

ip_pair "runpy.run_path" "import runpy; runpy.run_path('FILE')" ./posts.py ./quiet.py
ip_pair "exec of open(...).read()" "exec(open('FILE').read())" ./posts.py ./quiet.py
ip_pair "runpy.run_path by an absolute path" "import runpy; runpy.run_path('FILE')" "$IP/posts.py" "$IP/quiet.py"
run_at "python3 -c 'import runpy; runpy.run_path(\"./posts.py\")'" "$IP"
read_refused "#3397 runpy.run_path in code the shell quotes with ' is refused"
run_at "D=$IP; python3 -c \"import runpy; runpy.run_path('\$D/posts.py')\"" "$T"
read_refused "#3397 runpy.run_path by a path through the outer shell's variable is refused"
says "#3397 and that refusal names the file" "posts.py"
run_at "D=$IP; python3 -c \"exec(open('\$D/posts.py').read())\"" "$T"
read_refused "#3397 exec of open(...).read() by a path through the outer shell's variable is refused"
says "#3397 and that refusal names the file" "posts.py"
run_at "D=$IP; python3 -c \"import runpy; runpy.run_path('\$D/quiet.py')\"" "$T"
allowed "#3397 runpy.run_path of the quiet twin through that variable passes"
run_at "D=$IP; python3 -c \"exec(open('\$D/quiet.py').read())\"" "$T"
allowed "#3397 exec of open(...).read() of the quiet twin through that variable passes"
# A variable the gate cannot work out leaves the file unread, which is refused as unread.
run_at "D=\"\$(mktemp -d)\"; python3 -c \"import runpy; runpy.run_path('\$D/quiet.py')\"" "$IP"
read_refused "#3397 runpy.run_path by a path through a shell variable the gate cannot work out is refused"
says "#3397 and that refusal says the path cannot be worked out" "cannot work out"
run_at "python3 -c 'import runpy; runpy.run_path(\"\$D/quiet.py\")'" "$IP"
allowed "#3397 a \$ the shell leaves alone inside ' is the code's own text, naming no file, and passes"

echo "slack drafts only: the other ways code given to python3 has to run a file it names (claude-config#3397)"

ip_pair "compile then exec" "exec(compile(open('FILE').read(), 'x', 'exec'))" ./posts.py ./quiet.py
ip_pair "exec inside a with block" "with open('FILE') as f:
    exec(f.read())" ./posts.py ./quiet.py
ip_pair "text read into a name, then exec" "src = open('FILE').read(); exec(src)" ./posts.py ./quiet.py
ip_pair "a path kept in a name, then runpy.run_path" "import runpy; p = 'FILE'; runpy.run_path(p)" ./posts.py ./quiet.py
ip_pair "a helper shaped like execfile" "def execfile(p):
    exec(open(p).read())
execfile('FILE')" ./posts.py ./quiet.py
ip_pair "eval of text read from a file" "eval(open('FILE').read())" ./expr.txt ./sum.txt
ip_pair "exec of pathlib's read_text" "import pathlib; exec(pathlib.Path('FILE').read_text())" ./posts.py ./quiet.py
ip_pair "exec of io.open" "import io; exec(io.open('FILE').read())" ./posts.py ./quiet.py
ip_pair "exec of codecs.open" "import codecs; exec(codecs.open('FILE').read())" ./posts.py ./quiet.py
ip_pair "importlib's spec_from_file_location" "import importlib.util; s = importlib.util.spec_from_file_location('m', 'FILE'); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)" ./posts.py ./quiet.py
ip_pair "importlib's SourceFileLoader" "from importlib.machinery import SourceFileLoader; SourceFileLoader('m', 'FILE').load_module()" ./posts.py ./quiet.py
ip_pair "a file with no extension" "import runpy; runpy.run_path('FILE')" noext qnoext
ip_pair "a path joined with os.path.join" "import os, runpy; runpy.run_path(os.path.join('sub', 'FILE'))" deep.py calm.py
ip_pair "a path put together with +" "import runpy; runpy.run_path('sub/' + 'FILE')" deep.py calm.py
ip_pair "a path in an f-string" "import runpy; d = 'sub'; runpy.run_path(f'{d}/FILE')" deep.py calm.py
ip_pair "a path after os.chdir" "import os, runpy; os.chdir('sub'); runpy.run_path('FILE')" deep.py calm.py
ip_pair "subprocess run on sys.executable and the file" "import subprocess, sys; subprocess.run([sys.executable, 'FILE'])" ./posts.py ./quiet.py
ip_pair "subprocess run on python3 and the file" "import subprocess; subprocess.run(['python3', 'FILE'])" posts.py quiet.py
ip_pair "subprocess run on a shell and a script with no extension" "import subprocess; subprocess.run(['bash', 'FILE'])" shrun shcalm
ip_pair "subprocess run on a command line" "import subprocess; subprocess.run('python3 FILE', shell=True)" posts.py quiet.py
ip_pair "os.system" "import os; os.system('python3 FILE')" ./posts.py ./quiet.py
ip_pair "os.popen" "import os; os.popen('python3 FILE').read()" ./posts.py ./quiet.py
ip_pair "os.execv" "import os, sys; os.execv(sys.executable, [sys.executable, 'FILE'])" ./posts.py ./quiet.py
ip_pair "os.execlp" "import os; os.execlp('python3', 'python3', 'FILE')" ./posts.py ./quiet.py
run_at "P=./posts.py python3 -c \"import os, runpy; runpy.run_path(os.environ['P'])\"" "$IP"
read_refused "#3397 runpy.run_path by a path from a variable the command sets for python3 is refused"
run_at "P=./quiet.py python3 -c \"import os, runpy; runpy.run_path(os.environ['P'])\"" "$IP"
allowed "#3397 and of the quiet twin the same way passes"
run_at "python3 -c 'import sys; exec(sys.stdin.read())' < posts.py" "$IP"
read_refused "#3397 code that runs its input, fed the file that posts with <, is refused"
says "#3397 and that refusal names the file" "posts.py"
run_at "python3 -c 'import sys; exec(sys.stdin.read())' < quiet.py" "$IP"
allowed "#3397 and fed the quiet twin passes"
run_at "python3 -c 'import sys; print(len(sys.stdin.read()))' < posts.py" "$IP"
allowed "#3397 code that only counts its input, fed the file that posts, passes"

echo "slack drafts only: a module run by its name is read as an import of it is (claude-config#3397)"

ip_mod() { # ip_mod <what> <Python holding MOD> <a module that posts> <its twin that does not>
  ip_code "${2//MOD/$3}"
  read_refused "#3397 $1, of a module that posts, is refused"
  ip_code "${2//MOD/$4}"
  allowed "#3397 $1, of a module that does not post, passes"
}
ip_mod "runpy.run_module" "import runpy; runpy.run_module('MOD')" posts quiet
ip_mod "runpy.run_module of a package" "import runpy; runpy.run_module('MOD')" pkg qpkg
ip_mod "runpy.run_module behind a sys.path change" "import runpy, sys; sys.path.insert(0, 'sub'); runpy.run_module('MOD')" deep calm
ip_mod "importlib.import_module" "import importlib; importlib.import_module('MOD')" posts quiet
ip_mod "__import__" "__import__('MOD')" posts quiet
ip_code "import runpy; runpy.run_module('json.tool')"
allowed "#3397 runpy.run_module of a standard library module passes, as python3 -m of it does"

echo "slack drafts only: code python3 reads from its input is read the same way (claude-config#3397)"

run_at "python3 - <<'EOF'
import runpy
runpy.run_path('./posts.py')
EOF" "$IP"
read_refused "#3397 runpy.run_path in code fed to python3 - in a heredoc is refused"
run_at "python3 - <<'EOF'
import runpy
runpy.run_path('./quiet.py')
EOF" "$IP"
allowed "#3397 and of the quiet twin passes"
run_at "python3 <<'EOF'
exec(open('./posts.py').read())
EOF" "$IP"
read_refused "#3397 exec of open(...).read() in code fed to python3 in a heredoc is refused"
run_at "python3 <<'EOF'
exec(open('./quiet.py').read())
EOF" "$IP"
allowed "#3397 and of the quiet twin passes"
run_at "python3 - <<EOF
import runpy
runpy.run_path('\$HOME/quiet.py')
EOF" "$IP"
read_refused "#3397 a path the shell fills in inside a heredoc it expands is not worked out, and is refused"
says "#3397 and that refusal says the path cannot be worked out" "cannot work out"

echo "slack drafts only: a path the gate cannot work out is a file it never read, refused as unread (claude-config#3397)"

for code in "import runpy; runpy.run_path(input())" \
  "import glob, runpy; runpy.run_path(glob.glob('q*.py')[0])" \
  "import os; exec(open(os.environ['NOT_SET_HERE']).read())" \
  "import glob
for f in glob.glob('q*.py'):
    exec(open(f).read())" \
  "import importlib.util, json; s = importlib.util.spec_from_file_location('m', json.load(open('data.json'))['a'])"; do
  ip_code "$code"
  read_refused "#3397 a file run by a path the gate cannot work out is refused: ${code:0:60}"
  says "#3397 and the refusal says so: ${code:0:60}" "cannot work out"
done
# A file handed in the words after the code is read as it was before, by those words.
run_at "python3 -c 'import runpy, sys; runpy.run_path(sys.argv[1])' quiet.py" "$IP"
allowed "#3397 runpy.run_path of sys.argv[1], handed a quiet file, passes as before"
run_at "python3 -c 'import runpy, sys; runpy.run_path(sys.argv[1])' posts.py" "$IP"
read_refused "#3397 and handed the file that posts is refused as before"
run_at "python3 -c 'import sys
for f in sys.argv[1:]:
    exec(open(f).read())' quiet.py qnoext" "$IP"
allowed "#3397 exec of each file in sys.argv, handed quiet files, passes as before"
run_at "python3 -c 'import sys; p = sys.argv[1]; exec(open(p).read())' quiet.py" "$IP"
allowed "#3397 exec of a file whose path a name took from sys.argv, handed a quiet file, passes as before"
run_at "python3 -c 'import argparse, runpy; a = argparse.ArgumentParser(); a.add_argument(\"f\"); runpy.run_path(a.parse_args().f)' quiet.py" "$IP"
allowed "#3397 runpy.run_path of a path argparse read from the words, handed a quiet file, passes"
run_at "python3 -c 'import os, runpy, sys; runpy.run_path(os.path.abspath(sys.argv[1]))' quiet.py" "$IP"
allowed "#3397 runpy.run_path of a word tidied as a path, handed a quiet file, passes"
# A path made from what a word's file HOLDS is not a word the gate read (the lessons review of
# this change, 2026-11-22), and nor is the file open() is handed by keyword alone.
run_at "python3 -c 'import sys; exec(open(open(sys.argv[1]).read().strip()).read())' quiet.py" "$IP"
read_refused "#3397 exec of a file whose path is the text of a handed file is refused"
says "#3397 and that refusal says the path cannot be worked out" "cannot work out"
run_at "python3 -c 'import runpy, sys; p = open(sys.argv[1]).readline().strip(); runpy.run_path(p)' quiet.py" "$IP"
read_refused "#3397 and so is runpy.run_path of a name set from a handed file's text"
ip_code "exec(open(file=input()).read())"
read_refused "#3397 exec of a file open() is handed by keyword, by a path that cannot be worked out, is refused"
says "#3397 and that refusal says the path cannot be worked out" "cannot work out"

echo "slack drafts only: code that only reads a file as data is not read as running it (claude-config#3397)"

for code in "print(open('./posts.py').read())" \
  "print(len(open('posts.py').readlines()))" \
  "import json; print(json.load(open('./named.json')))" \
  "import json, sys; d = json.load(open('named.json')); print(sorted(d))" \
  "import pathlib; print(len(pathlib.Path('posts.py').read_text()))" \
  "import re; print(re.findall('url', open('posts.py').read()))" \
  "import os; print(os.path.getsize('posts.py'), os.path.exists('./named.json'))" \
  "import hashlib; print(hashlib.sha256(open('posts.py', 'rb').read()).hexdigest())" \
  "import ast; print(ast.dump(ast.parse(open('posts.py').read()))[:10])" \
  "import csv; print(list(csv.reader(open('named.json'))))" \
  "import os, sys, re, json, pathlib; print(json.loads(pathlib.Path('named.json').read_text()))"; do
  ip_code "$code"
  allowed "#3397 code that only reads a file as data passes: ${code:0:60}"
done
run_at "python3 - <<'EOF'
import json
with open('named.json') as f:
    print(json.load(f))
EOF" "$IP"
allowed "#3397 a heredoc that only reads a file as data passes"
ip_code "exec('print(1)')"
allowed "#3397 exec of text written in the code itself, naming no file, passes"
ip_code "import subprocess; print(subprocess.run(['git', 'status'], capture_output=True).stdout)"
allowed "#3397 a program started with words that name no file and no program the gate reads passes"
ip_code "import subprocess, json; print(json.load(open('./data.json')))"
allowed "#3397 code that can run code, naming a data file that names no endpoint, passes"
# Where the code can run code, the gate cannot tell a file it only reads from one it runs, and it
# falls toward refusing: the file is read as one the code may run.
ip_code "import subprocess, json; print(json.load(open('./named.json')))"
read_refused "#3397 code that can run code, naming a data file that names an endpoint, is refused"
ip_code "import subprocess; print(open('./posts.py').read())"
read_refused "#3397 code that can run code, printing a file that posts, is refused: the two cannot be told apart"
# "Can run code" is the gate's own answer, so it holds any module the gate does not know to be unable to.
ip_code "import shutil; shutil.copy('posts.py', 'copy.py')"
read_refused "#3397 code importing a module not known to be unable to run code, copying a file that posts, is refused"
ip_code "import shutil; shutil.copy('quiet.py', 'copy.py')"
allowed "#3397 and copying the quiet twin passes"
# A file the code opens only to write is not one it reads, so it is not read as one it may run; one
# it opens to read and write is.
ip_code "import subprocess; open('posts.py', 'w').write('x')"
allowed "#3397 code that can run code and opens a file that posts only to write it passes"
ip_code "import subprocess; open('posts.py', 'r+').write('x')"
read_refused "#3397 and opening it to read and write is refused"
ip_code "import runpy; runpy.run_path(open('posts.py', 'a').name)"
read_refused "#3397 and a file opened only to write whose name is then run is refused as a path that cannot be worked out"

echo "slack drafts only: a judgement kept in the cache does not outlive the file it read (claude-config#3397)"

printf '%s\n' 'print(1)' > "$IP/later/job.py"
ip_code "import runpy; runpy.run_path('job.py')" "$IP/later"
allowed "#3397 a file that does not post yet passes"
cp "$IP/posts.py" "$IP/later/job.py"
ip_code "import runpy; runpy.run_path('job.py')" "$IP/later"
read_refused "#3397 and once it posts the same call is refused, not served from the cache"
ip_code "import runpy; runpy.run_path('soon.py')" "$IP/later"
allowed "#3397 a path naming no file yet passes"
cp "$IP/posts.py" "$IP/later/soon.py"
ip_code "import runpy; runpy.run_path('soon.py')" "$IP/later"
read_refused "#3397 and once a file that posts is there the same call is refused, not served from the cache"

echo "slack drafts only: the same code in a script on disk (claude-config#3397)"

# A file that posts is found there too; a path that cannot be worked out is left as it was there,
# as a file a script runs through a variable is (#2683).
printf '%s\n' "python3 -c \"import runpy; runpy.run_path('./posts.py')\"" > "$IP/wrap.sh"
printf '%s\n' "python3 -c \"import runpy; runpy.run_path('./quiet.py')\"" > "$IP/wrapq.sh"
printf '%s\n' "python3 -c \"import runpy; runpy.run_path(input())\"" > "$IP/wrapu.sh"
run_at "bash wrap.sh" "$IP"
read_refused "#3397 a script on disk whose inline Python runs a file that posts is refused"
run_at "bash wrapq.sh" "$IP"
allowed "#3397 and one whose inline Python runs the quiet twin passes"
run_at "bash wrapu.sh" "$IP"
allowed "#3397 and one whose inline Python runs a path that cannot be worked out is left as it was"
# There, a file is read as one the code may run only where the code hands it to something that runs
# a file. A file it names any other way is left as it was: tests/test-readme-mods-table.sh loads a
# module by its path and then reads README.md, which names the endpoints where it describes this
# gate, and the gate's own suite holds that a session can run that suite (claude-config#2678).
printf '%s\n' "python3 -c \"import subprocess, json; print(json.load(open('./named.json')))\"" > "$IP/wrapd.sh"
run_at "bash wrapd.sh" "$IP"
allowed "#3397 a script on disk whose inline Python can run code and only reads a data file naming an endpoint is left as it was"
printf '%s\n' "python3 - \"\$1\" <<'PY'" 'import importlib.util, os, sys' \
  'spec = importlib.util.spec_from_file_location("m", sys.argv[1])' \
  'lines = open(os.path.join(os.path.dirname(sys.argv[1]), "named.json")).read()' 'PY' > "$IP/wraph.sh"
run_at "bash wraph.sh $IP/quiet.py" "$IP"
allowed "#3397 and so is one that loads a module by a path it is handed and reads such a file beside it"
printf '%s\n' "python3 -c \"import json; exec(open('./posts.py').read())\"" > "$IP/wrape.sh"
run_at "bash wrape.sh" "$IP"
read_refused "#3397 while one whose inline Python execs a file that posts is refused there too"
printf '%s\n' "python3 -c \"import subprocess; subprocess.run(['python3', 'posts.py'])\"" > "$IP/wraps.sh"
run_at "bash wraps.sh" "$IP"
read_refused "#3397 and one whose inline Python starts python3 on a file that posts"

echo "slack drafts only: the ways that were read before this rule still are (claude-config#3397)"

for runs in "python3 - < posts.py" "python3 < posts.py" "cat posts.py | python3" "python3 -m posts" \
  "python3 -m pkg" "cd / && PYTHONPATH=$IP python3 -m posts" \
  "python3 -c 'import posts'" "python3 -c 'import sys; sys.path.insert(0, \"sub\"); import deep'"; do
  run_at "$runs" "$IP"
  read_refused "#3397 read before this rule, and still refused: $runs"
done
for runs in "python3 - < quiet.py" "python3 < quiet.py" "cat quiet.py | python3" "python3 -m quiet" \
  "python3 -m qpkg" "python3 -c 'import quiet'"; do
  run_at "$runs" "$IP"
  allowed "#3397 and its quiet twin still passes: $runs"
done

echo "slack drafts only: a folder holding __main__.py that the code names is read as that file (claude-config#3397)"

# runpy.run_path, and python3 started on it, run the __main__.py of a folder handed in place of a file.
ip_pair "runpy.run_path of a folder holding __main__.py" "import runpy; runpy.run_path('FILE')" pkg qpkg
ip_pair "subprocess run on python3 and a folder holding __main__.py" "import subprocess; subprocess.run(['python3', 'FILE'])" pkg qpkg
ip_pair "a folder holding __main__.py behind os.chdir" "import os, runpy; os.chdir('later'); runpy.run_path('../FILE')" pkg qpkg

echo "slack drafts only: code the command writes out and feeds python3 on its input is read the same way (claude-config#3397)"

for feed in "python3 <<< \"CODE\"" "echo \"CODE\" | python3" "printf '%s\\n' \"CODE\" | python3 -"; do
  how="${feed%% *} ...${feed: -10}"
  code="exec(open('./posts.py').read())"
  run_at "${feed//CODE/$code}" "$IP"
  read_refused "#3397 exec of open(...).read() in code written out and fed to python3 is refused: $how"
  says "#3397 and that refusal names the file: $how" "posts.py"
  code="import runpy; runpy.run_path('./posts.py')"
  run_at "${feed//CODE/$code}" "$IP"
  read_refused "#3397 runpy.run_path in code written out and fed to python3 is refused: $how"
  code="exec(open('./quiet.py').read())"
  run_at "${feed//CODE/$code}" "$IP"
  allowed "#3397 and of the quiet twin passes: $how"
  code="print(open('./posts.py').read())"
  run_at "${feed//CODE/$code}" "$IP"
  allowed "#3397 and code fed that way that only reads the file as data passes: $how"
done

echo "slack drafts only: code this python3 cannot parse that names a way to run a file is refused as unread (claude-config#3397)"

# The reading of such code is of its quoted strings alone, so a path it builds is never seen. The
# gate's python3 can be older than the one the command starts, so code it cannot parse may still run.
ip_code "print 'x'; exec(open(raw_input()).read())"
read_refused "#3397 code the gate cannot parse, running a file by a path it builds, is refused"
says "#3397 and the refusal says it cannot be parsed" "cannot parse"
ip_code "print 'x'; exec(open('./posts.py').read())"
read_refused "#3397 code the gate cannot parse, running a file that posts by a path written out, is refused"
says "#3397 and that refusal names the file" "posts.py"
ip_code "print 'x'; y = 1"
allowed "#3397 code the gate cannot parse that names no way to run a file passes as before"
# It cannot tell the word from the call there, and falls toward refusing.
ip_code "print 'x'; y = 'exec'"
read_refused "#3397 code the gate cannot parse that only holds the word exec in a string is refused: the two cannot be told apart"
printf '%s\n' "python3 -c \"print 'x'; exec(open(raw_input()).read())\"" > "$IP/wrapp.sh"
run_at "bash wrapp.sh" "$IP"
allowed "#3397 and the same code in a script on disk is left as it was"

echo "slack drafts only: an error inside the reading refuses the call, never lets it through (claude-config#3397)"

# The gate's own code, with the one step of this reading that gathers what the code names made to
# fail on a marker. The wrapper refuses a judge that failed (claude-config#2302), and nothing between
# it and this reading may turn the failure into an answer. The control is the same copy without it.
mkdir -p "$T/failing"
cp "$HOOK" "$T/failing/slack-drafts-only-gate.sh"
ln -s "$DIR/lib" "$T/failing/lib"
cat > "$T/failing/slack_drafts_only_gate.py" <<'PY'
import importlib.util, os
spec = importlib.util.spec_from_file_location("gate", os.environ["REAL_GATE_3397"])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
real = gate.Judge.py_names
def failing(self, nodes, *a, **k):
    if any(getattr(n, "value", None) == "FAILS-3397" for n in nodes):
        raise RuntimeError("made to fail by the suite")
    return real(self, nodes, *a, **k)
gate.Judge.py_names = failing
gate.main()
PY
run_failing() { # run_failing <command>: judged by the copy whose gathering fails on FAILS-3397
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  OUT="$(payload Bash "$(bash_input "$1")" "$IP" | REAL_GATE_3397="$DIR/slack_drafts_only_gate.py" bash "$T/failing/slack-drafts-only-gate.sh" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
run_failing "python3 -c \"import runpy; runpy.run_path('./quiet.py'); print('plain')\""
allowed "#3397 the copy made to fail judges code as the gate does where nothing fails"
run_failing "python3 -c \"import runpy; runpy.run_path('./posts.py'); print('plain')\""
refused "#3397 and refuses a file that posts as the gate does"
run_failing "python3 -c \"import runpy; runpy.run_path('./quiet.py'); print('FAILS-3397')\""
refused "#3397 a reading that fails part way is refused, not taken as code that names nothing"
says "#3397 and that refusal says the call could not be judged" "could not judge"
run_failing "python3 <<'EOF'
import runpy
runpy.run_path('./quiet.py'); print('FAILS-3397')
EOF"
refused "#3397 and so is one that fails on code fed in a heredoc"
says "#3397 and that refusal says the call could not be judged" "could not judge"

echo "slack drafts only: a file the code runs that is not text is one the gate cannot read (claude-config#3397)"

# runpy.run_path and zipimport run the __main__.py inside an archive, which the gate does not open.
# The archives are made by the standard library's own tool from the two __main__.py files above.
( cd "$IP/pkg" && python3 -m zipfile -c ../app.zip __main__.py ) && ( cd "$IP/qpkg" && python3 -m zipfile -c ../quiet.zip __main__.py )
if [ -s "$IP/app.zip" ] && [ -s "$IP/quiet.zip" ]; then
  ip_code "import runpy; runpy.run_path('app.zip')"
  read_refused "#3397 runpy.run_path of an archive whose __main__.py posts is refused"
  ip_code "import runpy; runpy.run_path('quiet.zip')"
  read_refused "#3397 runpy.run_path of an archive is refused whatever it holds: the gate cannot read it"
  says "#3397 and that refusal says the file is not text" "not text"
  ip_code "import zipimport; zipimport.zipimporter('quiet.zip').load_module('__main__')"
  read_refused "#3397 zipimport of an archive is refused the same way"
  ip_code "import zipfile; print(zipfile.ZipFile('quiet.zip').namelist())"
  allowed "#3397 code that only lists what an archive holds passes"
else
  check "#3397 the archives for these cases could be made" "python3 -m zipfile made no archive, so the cases were not run"
fi

echo "slack drafts only: code the shell fills in outside a string, naming a way to run a file, is refused as unread (claude-config#3397)"

run_at "python3 -c \"exec(open(\$F).read())\"" "$IP"
read_refused "#3397 code that execs a file by a value the shell fills in outside a string is refused"
says "#3397 and the refusal says the shell fills it in" "the shell fills in"
run_at "python3 -c \"import time, sys; sys.stdout.write(str(time.time() - \$N))\"" "$IP"
allowed "#3397 code holding a value outside a string that names no way to run a file passes, as #3278 holds"
run_at "N=3; python3 -c \"print(\$N + 1)\"" "$IP"
allowed "#3397 code holding a value the gate can work out passes"
run_at "python3 -c \"print('\$N')\"" "$IP"
allowed "#3397 code holding a value it cannot work out inside a string, running nothing, passes"
# Not covered here: code the shell fills in whole (python3 -c "$(cat posts.py)", python3 -c "$CODE"),
# which names no way to run a file as it is written. Measured 2026-11-22: each passes where the
# file posts. Refusing every piece of code the shell fills in outside a string refused eight cases
# of test-slack-drafts-python-imports.sh (#3278), so that stays as it was and is recorded.

echo "slack drafts only: a call that runs the file at a path, handed an archive or a folder whose __main__ is not text, is refused as unread (claude-config#3441)"

# Measured on main at bfc43f1b53 on 2026-11-24, in this harness: every case refused below passed.
# An archive was told from text by a NUL in its first line, so one with text in front of it read as
# a script that names nothing, a path under an archive named no file, and a folder was read only
# for a __main__.py. What Python itself does was measured the same day with files that only print
# (Python 3.14.4): handed a file whose last 65,557 bytes hold a zip end record, python3 and
# runpy.run_path run the __main__.py inside it, whatever the file is called and whatever text
# stands in front; handed a path under such a file (deep.zip/inner) they run the __main__.py under
# that path inside it; handed a folder with a __main__.pyc and no __main__.py they run that.
#
# The archives are made by the standard library's own tools from folders made here, which runs none
# of their code: one zipapp writes with a #! line in front, one with a Python file's text in front,
# one holding its __main__.py under a folder inside it. And a folder whose only __main__ is
# compiled, and one holding a package named __main__ beside a quiet __main__.py.
P="$T/g3441"
mkdir -p "$P/sub" "$P/pkg" "$P/qpkg" "$P/nomain" "$P/pycdir" "$P/mpkg/__main__" "$P/inner/inner" "$P/qinner/inner" "$P/fails3441"
cp "$IP/posts.py" "$IP/quiet.py" "$P/"
cp "$P/posts.py" "$P/pkg/__main__.py"
cp "$P/quiet.py" "$P/qpkg/__main__.py"
cp "$P/quiet.py" "$P/nomain/other.py"
cp "$P/quiet.py" "$P/mpkg/__main__.py"
cp "$P/posts.py" "$P/mpkg/__main__/__init__.py"
cp "$P/posts.py" "$P/inner/inner/__main__.py"
cp "$P/quiet.py" "$P/qinner/inner/__main__.py"
printf '%s\n' "python3 -c \"import runpy; runpy.run_path('quiet.pyz')\"" > "$P/wraps.sh"
( cd "$P/pkg" && python3 -m zipfile -c ../app.zip __main__.py ) \
  && ( cd "$P/inner" && python3 -m zipfile -c ../deep.zip inner/ ) && ( cd "$P/qinner" && python3 -m zipfile -c ../qdeep.zip inner/ ) \
  && ( cd "$P" && python3 -m zipapp qpkg -o quiet.pyz -p '/usr/bin/env python3' ) \
  && ( cd "$P" && python3 -c 'import py_compile; py_compile.compile("posts.py", cfile="pycdir/__main__.pyc")' )
cat "$P/quiet.py" "$P/app.zip" > "$P/front.py" 2>/dev/null
p_code() { run_at "python3 -c \"$1\"" "$P"; } # p_code <Python quoting with ' only>
unread_3441() { # unread_3441 <what> <Python quoting with ' only>: refused as something the gate could not read
  p_code "$2"
  read_refused "#3441 $1 is refused"
  says "#3441 $1: the refusal says the gate could not check it" "could not check"
}
if [ -s "$P/app.zip" ] && [ -s "$P/deep.zip" ] && [ -s "$P/qdeep.zip" ] && [ -s "$P/quiet.pyz" ] \
    && [ -s "$P/pycdir/__main__.pyc" ] && [ -s "$P/front.py" ]; then
  unread_3441 "runpy.run_path of an archive with a #! line in front" "import runpy; runpy.run_path('quiet.pyz')"
  says "#3441 and that refusal says it is an archive" "an archive"
  unread_3441 "runpy.run_path of an archive with a Python file's text in front" "import runpy; runpy.run_path('front.py')"
  unread_3441 "runpy.run_path of a path under an archive whose __main__.py posts" "import runpy; runpy.run_path('deep.zip/inner')"
  unread_3441 "runpy.run_path of a path under an archive that posts nothing" "import runpy; runpy.run_path('qdeep.zip/inner')"
  says "#3441 and that refusal names the archive" "qdeep.zip"
  unread_3441 "runpy.run_path of a folder whose only __main__ is compiled" "import runpy; runpy.run_path('pycdir')"
  says "#3441 and that refusal names the compiled file" "__main__.pyc"
  unread_3441 "runpy.run_path of a folder holding a package named __main__" "import runpy; runpy.run_path('mpkg')"
  unread_3441 "zipimport of an archive with a #! line in front" "import zipimport; zipimport.zipimporter('quiet.pyz').load_module('__main__')"
  unread_3441 "an archive with a #! line in front, by a name set to its path" "import runpy; p = 'quiet.pyz'; runpy.run_path(p)"
  unread_3441 "an archive with a #! line in front, behind os.chdir" "import os, runpy; os.chdir('sub'); runpy.run_path('../quiet.pyz')"
  run_at "python3 -c \"import runpy, sys; runpy.run_path(sys.argv[1])\" quiet.pyz" "$P"
  read_refused "#3441 an archive with a #! line in front, handed in the words after the code, is refused"
  says "#3441 and that refusal says the gate could not check it" "could not check"
  run_at "python3 <<'EOF'
import runpy
runpy.run_path('quiet.pyz')
EOF" "$P"
  read_refused "#3441 the same call in code fed in a heredoc is refused"
  says "#3441 and that refusal says the gate could not check it" "could not check"
  # What runs nothing the gate cannot read passes: a folder with a __main__.py that posts nothing,
  # a folder with no __main__ at all, a plain script (which is no archive), and an archive that
  # code only lists or reads.
  p_code "import runpy; runpy.run_path('qpkg')"
  allowed "#3441 runpy.run_path of a folder whose __main__.py posts nothing passes"
  p_code "import runpy; runpy.run_path('nomain')"
  allowed "#3441 runpy.run_path of a folder holding no __main__ passes"
  p_code "import runpy; runpy.run_path('quiet.py')"
  allowed "#3441 runpy.run_path of a plain script is not taken for an archive, and passes"
  p_code "import zipfile; print(zipfile.ZipFile('quiet.pyz').namelist())"
  allowed "#3441 code that only lists what the archive holds passes"
  run_at "python3 -c \"import sys; print(len(open(sys.argv[1], 'rb').read()))\" quiet.pyz" "$P"
  allowed "#3441 code that only reads an archive it is handed passes"
  # And what did refuse before still does: a folder whose __main__.py posts.
  p_code "import runpy; runpy.run_path('pkg')"
  read_refused "#3441 runpy.run_path of a folder whose __main__.py posts is refused, as before"
  # In a script on disk what cannot be read is left as it was, as an unread feed is.
  run_at "bash wraps.sh" "$P"
  allowed "#3441 the same call in a script on disk is left as it was"
  # A judgement kept in the cache does not outlive what it read: a script that becomes an archive,
  # and a folder that gains a package named __main__. The first judgement of each is kept, which
  # the trace says, so the second is a real miss and not a cache that never held it.
  mkdir -p "$P/later/grows"
  cp "$P/quiet.py" "$P/later/job.py"
  cp "$P/quiet.py" "$P/later/grows/__main__.py"
  export SLACK_GATE_CACHE_TRACE="$T/trace3441"
  : > "$SLACK_GATE_CACHE_TRACE"
  run_at "python3 -c \"import runpy; runpy.run_path('job.py')\"" "$P/later"
  allowed "#3441 a plain script handed to runpy.run_path passes"
  run_at "python3 -c \"import runpy; runpy.run_path('job.py')\"" "$P/later"
  allowed "#3441 and passes again"
  if grep -q '^hit' "$SLACK_GATE_CACHE_TRACE"; then
    check "#3441 that judgement is kept and answered from the cache, the reading of the file's end included" ok
  else
    check "#3441 that judgement is kept and answered from the cache, the reading of the file's end included" "the cache traced: $(tr '\n' '|' < "$SLACK_GATE_CACHE_TRACE" | cut -c1-300)"
  fi
  cp "$P/front.py" "$P/later/job.py"
  run_at "python3 -c \"import runpy; runpy.run_path('job.py')\"" "$P/later"
  read_refused "#3441 and once the file is an archive the same call is refused, not served from the cache"
  run_at "python3 -c \"import runpy; runpy.run_path('grows')\"" "$P/later"
  allowed "#3441 a folder whose __main__.py posts nothing passes"
  mkdir -p "$P/later/grows/__main__"
  cp "$P/posts.py" "$P/later/grows/__main__/__init__.py"
  run_at "python3 -c \"import runpy; runpy.run_path('grows')\"" "$P/later"
  read_refused "#3441 and once it holds a package named __main__ the same call is refused, not served from the cache"
  unset SLACK_GATE_CACHE_TRACE
else
  check "#3441 the archives for these cases could be made" "python3 -m zipfile, zipapp or py_compile made nothing, so the cases were not run"
fi

echo "slack drafts only: an error while reading what a path runs refuses the call (claude-config#3441)"

# As for #3397 above: the gate's own code, with the step that says what a path runs made to fail on
# a marker in the path. The control is the same copy on a path without it.
mkdir -p "$T/failing3441"
cp "$HOOK" "$T/failing3441/slack-drafts-only-gate.sh"
ln -s "$DIR/lib" "$T/failing3441/lib"
cat > "$T/failing3441/slack_drafts_only_gate.py" <<'PY'
import importlib.util, os
spec = importlib.util.spec_from_file_location("gate", os.environ["REAL_GATE_3441"])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
real = gate.Judge.py_handed
def failing(self, path, *a, **k):
    if "fails3441" in path:
        raise RuntimeError("made to fail by the suite")
    return real(self, path, *a, **k)
gate.Judge.py_handed = failing
gate.main()
PY
run_failing_3441() { # run_failing_3441 <command>: judged by the copy whose reading fails on fails3441
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  OUT="$(payload Bash "$(bash_input "$1")" "$P" | REAL_GATE_3441="$DIR/slack_drafts_only_gate.py" bash "$T/failing3441/slack-drafts-only-gate.sh" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
run_failing_3441 "python3 -c \"import runpy; runpy.run_path('qpkg')\""
allowed "#3441 the copy made to fail judges code that runs a quiet folder as the gate does where nothing fails"
run_failing_3441 "python3 -c \"import runpy; runpy.run_path('fails3441')\""
refused "#3441 a reading of a path code runs that fails part way is refused, not taken as a path that runs nothing"
says "#3441 and that refusal says the call could not be judged" "could not judge"

echo "slack drafts only: python3 handed a folder is judged by the __main__.py it runs (claude-config#3441)"

# Measured on main at bfc43f1b53 on 2026-11-24, in this harness: `python3 pkg`, `python3 ./pkg/` and
# every spelling below passed where pkg/__main__.py posts, and so did `python3 app.zip` where the
# archive holds one. A word naming a folder names no file, so nothing was read for it.
mkdir -p "$P/qpycdir"
printf '%s\n' 'import runpy, sys' 'runpy.run_path(sys.argv[1])' > "$P/runner.py"
printf '%s\n' 'import sys' 'print(len(sys.argv[1]))' > "$P/reader.py"
printf '%s\n' 'python3 pkg' > "$P/runs-pkg.sh"
printf '%s\n' 'python3 qpkg' > "$P/runs-qpkg.sh"
printf '%s\n' 'python3 quiet.zip' > "$P/runs-zip.sh"
ln -s pkg "$P/link"
ln -s qpkg "$P/qlink"
h_run() { run_at "$1" "${2:-$P}"; }
h_pair() { # h_pair <a command holding DIR> <a folder whose __main__.py posts> <its twin>
  h_run "${1//DIR/$2}"
  read_refused "#3441 a folder whose __main__.py posts is refused: ${1//DIR/$2}"
  says "#3441 and the refusal names the file python3 runs: ${1//DIR/$2}" "__main__.py"
  h_run "${1//DIR/$3}"
  allowed "#3441 and its twin whose __main__.py posts nothing passes: ${1//DIR/$3}"
}

h_run "python3 pkg/__main__.py"
read_refused "#3441 the control: python3 run on the folder's __main__.py by its path is refused"
h_run "python3 qpkg/__main__.py"
allowed "#3441 the control: and on the quiet folder's passes"

h_pair "python3 DIR" pkg qpkg
h_pair "python3 ./DIR/" pkg qpkg
h_pair "python3 $P/DIR" pkg qpkg
h_pair "python3 DIR one two" pkg qpkg
h_pair "python3 DIR" link qlink
# Options before the folder, and the other names the interpreter goes by.
h_pair "python3 -I DIR" pkg qpkg
h_pair "python3 -B DIR" pkg qpkg
h_pair "python3 -X dev DIR" pkg qpkg
h_pair "python3 -u -W ignore DIR" pkg qpkg
h_pair "python3 -- DIR" pkg qpkg
h_pair "python DIR" pkg qpkg
h_pair "python3.12 DIR" pkg qpkg
h_pair "/usr/bin/python3 DIR" pkg qpkg
h_pair "env python3 DIR" pkg qpkg
h_pair "nohup python3 DIR" pkg qpkg
h_pair "pypy3 DIR" pkg qpkg
# Through a variable the command sets, a cd, a shell handed the command, a script on disk.
h_pair "D=DIR; python3 \"\$D\"" pkg qpkg
h_pair "cd DIR && python3 ." pkg qpkg
h_pair "cd sub && python3 ../DIR" pkg qpkg
h_pair "bash -c 'python3 DIR'" pkg qpkg
h_pair "bash runs-DIR.sh" pkg qpkg
# A pattern the shell fills in with the folder before python3 starts.
h_pair "python3 DIR*" pk qpk
h_run "python3 {pkg,qpkg}"
read_refused "#3441 a brace pattern naming the folder whose __main__.py posts is refused"
h_run "python3 {qpkg,nomain}"
allowed "#3441 and one naming only folders that post nothing passes"
h_run "python3 'pk*'"
allowed "#3441 a quoted pattern is python3's own text, which names no folder, and passes"
# A folder an earlier command of the same call makes.
h_run "mkdir made && cp posts.py made/__main__.py && python3 made"
read_refused "#3441 a folder the same command makes around a file that posts is refused"
h_run "mkdir made && cp quiet.py made/__main__.py && python3 made"
allowed "#3441 and one it makes around a quiet file passes"
h_run "cp -r pkg copied && python3 copied"
read_refused "#3441 a folder the same command copies from one whose __main__.py posts is refused"
h_run "cp -r qpkg copied && python3 copied"
allowed "#3441 and a copy of the quiet one passes"
# Inline Python that starts python3 on the folder by a command line it holds.
h_run "python3 -c \"import os; os.system('python3 pkg')\""
read_refused "#3441 inline code whose command line starts python3 on the folder is refused"
h_run "python3 -c \"import os; os.system('python3 qpkg')\""
allowed "#3441 and on the quiet folder passes"
# A folder handed to a script that runs what it is handed, as a file handed to it is read.
h_run "python3 runner.py posts.py"
read_refused "#3441 the control: a script that runs what it is handed, handed a file that posts, is refused"
h_run "python3 runner.py pkg"
read_refused "#3441 the same script handed a folder whose __main__.py posts is refused"
h_run "python3 runner.py qpkg"
allowed "#3441 and handed the quiet folder passes"
h_run "python3 reader.py pkg"
allowed "#3441 a script that only reads its arguments, handed the folder, passes"

echo "slack drafts only: a folder python3 runs nothing from, or one that posts nothing, passes (claude-config#3441)"

h_run "python3 nomain"
allowed "#3441 a folder holding no __main__.py runs nothing and passes"
h_run "python3 quiet.py"
allowed "#3441 a plain script that posts nothing passes"
h_run "python3 quiet.py nomain"
allowed "#3441 a plain script handed a folder with no __main__.py passes"
h_run "ls pkg"
allowed "#3441 a program that only lists the folder passes"
h_run "python3 -m py_compile pkg/__main__.py"
allowed "#3441 compiling the folder's file runs none of it and passes, as before"

echo "slack drafts only: python3 handed an archive, or a folder whose __main__ is not text, is refused as unread (claude-config#3441)"

( cd "$P/qpkg" && python3 -m zipfile -c ../quiet.zip __main__.py ) \
  && ( cd "$P" && python3 -c 'import py_compile; py_compile.compile("quiet.py", cfile="qpycdir/__main__.pyc")' )
cp "$P/app.zip" "$P/named.py" 2>/dev/null
cp "$P/app.zip" "$P/noext" 2>/dev/null
h_unread() { # h_unread <what> <command>: refused as something the gate could not read
  h_run "$2"
  read_refused "#3441 $1 is refused: $2"
  says "#3441 and the refusal says the gate could not check it: $2" "could not check"
}
if [ -s "$P/app.zip" ] && [ -s "$P/quiet.zip" ] && [ -s "$P/deep.zip" ] && [ -s "$P/qdeep.zip" ] && [ -s "$P/quiet.pyz" ] \
    && [ -s "$P/pycdir/__main__.pyc" ] && [ -s "$P/qpycdir/__main__.pyc" ] && [ -s "$P/front.py" ]; then
  h_unread "python3 handed an archive whose __main__.py posts" "python3 app.zip"
  h_unread "python3 handed an archive is refused whatever it holds, so one that posts nothing" "python3 quiet.zip"
  h_unread "an archive by its full path" "python3 $P/quiet.zip"
  h_unread "an archive behind options" "python3 -I -X dev quiet.zip"
  h_unread "an archive a pattern names" "python3 quiet.z*"
  h_unread "an archive with a #! line in front" "python3 quiet.pyz"
  h_unread "an archive with a Python file's text in front" "python3 front.py"
  h_unread "an archive under a name that says Python" "python3 named.py"
  h_unread "an archive under a name that says nothing" "python3 noext"
  h_unread "a path under an archive, whose __main__.py posts" "python3 deep.zip/inner"
  h_unread "a path under an archive that posts nothing" "python3 qdeep.zip/inner"
  h_unread "a folder whose only __main__ is compiled, from a file that posts" "python3 pycdir"
  h_unread "a folder whose only __main__ is compiled, from a quiet file" "python3 qpycdir"
  h_unread "a folder holding a package named __main__ beside a quiet __main__.py" "python3 mpkg"
  h_unread "inline code that starts python3 on an archive" "python3 -c \"import subprocess; subprocess.run(['python3', 'app.zip'])\""
  h_unread "an archive the same command copies and runs" "cp quiet.zip run.zip && python3 run.zip"
  # In a script on disk what cannot be read is left as it was, as an unread feed is.
  h_run "bash runs-zip.sh"
  allowed "#3441 a script on disk that starts python3 on an archive is left as it was"
  # An archive python3 does not run is data: handed to a script after its own file, read by code
  # that can run nothing, listed, or handed to another program.
  h_run "python3 quiet.py quiet.zip"
  allowed "#3441 a plain script handed an archive as an argument passes"
  h_run "python3 -c \"import sys; print(len(open(sys.argv[1], 'rb').read()))\" quiet.zip"
  allowed "#3441 code that only reads an archive it is handed passes"
  h_run "python3 -m zipfile -l quiet.zip"
  allowed "#3441 listing an archive with the standard library's own tool passes"
  h_run "unzip -l quiet.zip"
  allowed "#3441 another program handed the archive passes"
  # A judgement kept in the cache does not outlive the folder it read.
  mkdir -p "$P/later/turns"
  cp "$P/quiet.py" "$P/later/turns/__main__.py"
  h_run "python3 turns" "$P/later"
  allowed "#3441 a folder whose __main__.py posts nothing passes"
  cp "$P/posts.py" "$P/later/turns/__main__.py"
  h_run "python3 turns" "$P/later"
  read_refused "#3441 and once its __main__.py posts the same command is refused, not served from the cache"
  h_run "python3 arrives" "$P/later"
  allowed "#3441 a word naming no folder yet passes"
  mkdir -p "$P/later/arrives"
  cp "$P/posts.py" "$P/later/arrives/__main__.py"
  h_run "python3 arrives" "$P/later"
  read_refused "#3441 and once a folder whose __main__.py posts is there the same command is refused, not served from the cache"
else
  check "#3441 the archives for these cases could be made" "python3 -m zipfile, zipapp or py_compile made nothing, so the cases were not run"
fi
run_failing_3441 "python3 qpkg"
allowed "#3441 the copy made to fail judges a quiet folder as the gate does where nothing fails"
run_failing_3441 "python3 fails3441"
refused "#3441 a reading of the folder python3 is handed that fails part way is refused"
says "#3441 and that refusal says the call could not be judged" "could not judge"

echo "slack drafts only: a Python command is read as python3 itself reads its options (claude-config#3539)"

# Measured on main at 35f85db5cd on 2026-11-24, in this harness, against what python3 3.14.4 and
# 3.9.6 themselves ran for 110 shapes of command line with scripts that only print (one run of each
# shape on each): every command below that python3 runs something that posts by was allowed.
#   * `python3 posts.py -m x` ran posts.py, and the gate read no file of a command holding the
#     word -m anywhere, for python3 or any other interpreter (`node post.js -m x`);
#   * `python3 -c'import posts'` and `python3 -Bc'import posts'` ran the code glued to -c, and the
#     gate took the word for an option and the next file for the script;
#   * `python3 -Wc posts.py` and `-Xc` ran posts.py (-W and -X take the rest of their word as
#     their value), and the gate took the word for -c and posts.py for the code;
#   * `python3 -BW quiet.py posts.py` ran posts.py (-W at the end of its word takes the next one),
#     and the gate took quiet.py for the script and posts.py for a file it is handed;
#   * `python3 -mdoc` ran the module doc, and the gate took a word of up to four letters before a
#     c for -c, so the module was never read;
#   * `python3 -- -post.py` ran the file named -post.py, and `python3 -- - <<EOF` the code on its
#     input, and the gate read neither a script whose name starts with a dash nor that code;
#   * `PYTHONPATH=onpath python3 -W error::warnmod.Loud quiet.py` imported warnmod before
#     quiet.py ran, which the gate never read as an import.
# What is held: each is refused, and its twin, the same words where nothing python3 runs posts,
# passes; a command the earlier reading refused is still refused, since that reading is kept and
# this one comes before it; an error inside the new reading refuses the call.
O="$T/g3539"
mkdir -p "$O/onpath"
cp "$IP/posts.py" "$O/posts.py"
cp "$IP/quiet.py" "$O/quiet.py"
cp "$IP/quiet.py" "$O/quietmod.py"
# Under a name no other suite's fixtures use: test-slack-drafts-unknown-program.sh reads this file's
# quoted commands in a folder of its own that holds a post.sh, where a command naming one posts.
cp "$IP/post.sh" "$O/sends3539.sh"
cp "$IP/calm.sh" "$O/calm.sh"
# The posting file named -m is in a folder of its own, where only the pair that runs it by that name
# is judged. Since #3600 a file whose name starts with a dash is read where it follows a script that
# runs what it is handed, so beside the other fixtures it would be one more file that posts in every
# twin holding the word -m after such a script, and each twin says nothing it runs posts.
mkdir -p "$O/dashm"
cp "$IP/posts.py" "$O/dashm/-m"
cp "$IP/quiet.py" "$O/dashm/quietmod.py"
cp "$IP/quiet.py" "$O/dashm/quiet.py"
cp "$IP/quiet.py" "$O/dashm/-quiet.py"
cp "$IP/posts.py" "$O/-post.py"
cp "$IP/quiet.py" "$O/-quiet.py"
cp "$IP/posts.py" "$O/doc.py"
cp "$IP/quiet.py" "$O/tic.py"
printf '%s\n' 'import runpy, sys' 'runpy.run_path(sys.argv[1])' > "$O/handed.py"
printf '%s\n' 'import runpy, sys' 'runpy.run_path(sys.argv[2])' > "$O/handed2.py"
printf '%s\n' 'python3 posts.py -m x' > "$O/run.sh"
printf '%s\n' 'python3 quiet.py -m x' > "$O/runcalm.sh"
printf '%s\n' 'fetch("https://slack.com/api/chat.postMessage", {method: "POST", body: "x"})' > "$O/post.js"
printf '%s\n' 'console.log(1)' > "$O/calm.js"
printf '%s\n' 'require "net/http"' 'Net::HTTP.post(URI("https://slack.com/api/chat.postMessage"), "x")' > "$O/post.rb"
printf '%s\n' 'puts 1' > "$O/calm.rb"
printf '%s\n' 'use LWP::UserAgent;' 'LWP::UserAgent->new->post("https://slack.com/api/chat.postMessage");' > "$O/post.pl"
printf '%s\n' 'print 1;' > "$O/calm.pl"
printf '%s\n' 'import urllib.request' 'urllib.request.urlopen("https://slack.com/api/chat.postMessage", data=b"x")' 'class Loud(Warning): pass' > "$O/onpath/warnmod.py"
printf '%s\n' 'class Loud(Warning): pass' > "$O/onpath/calmwarn.py"
o_run() { run_at "$1" "${2:-$O}"; }
o_pair() { # o_pair <what> <a command python3 runs something that posts by> <its twin, where nothing it runs posts>
  o_run "$2"
  read_refused "#3539 $1 is refused"
  o_run "$3"
  allowed "#3539 $1, where nothing it runs posts, passes"
}

# The word -m after the script is the script's own argument.
o_pair "a script with -m and a word after it" "python3 posts.py -m quietmod" "python3 quiet.py -m quietmod"
o_run "python3 posts.py -m quietmod"
says "#3539 and the refusal names the script" "posts.py"
o_pair "a script with -m as its last word" "python3 posts.py -m" "python3 quiet.py -m"
o_pair "a script behind an option, with -m after it" "python3 -B posts.py -m quietmod" "python3 -B quiet.py -m quietmod"
o_pair "a script after --, with -m after it" "python3 -- posts.py -m quietmod" "python3 -- quiet.py -m quietmod"
o_pair "a script with -- and then -m after it" "python3 posts.py -- -m" "python3 quiet.py -- -m"
o_pair "a script after -W, whose value is the word -m" "python3 -W -m posts.py" "python3 -W -m quiet.py"
o_pair "a script after -X, whose value is the word -m" "python3 -X -m posts.py" "python3 -X -m quiet.py"
o_pair "a script that runs the file it is handed, with -m after the file" "python3 handed.py posts.py -m x" "python3 handed.py quiet.py -m x"
o_pair "a script that runs the file it is handed after -m" "python3 handed2.py -m posts.py" "python3 handed2.py -m quiet.py"
o_run "python3 quiet.py -m posts.py"
allowed "#3539 a script that runs nothing, handed a file that posts after -m, passes"
o_pair "code in a heredoc that hands a shell its file, with -m after the file" "python3 - sends3539.sh -m <<'EOF'
import subprocess, sys
subprocess.run(['bash', sys.argv[1]])
EOF" "python3 - calm.sh -m <<'EOF'
import subprocess, sys
subprocess.run(['bash', sys.argv[1]])
EOF"
# The same words reached another way.
o_pair "the script and -m in a shell's -c string" "bash -c 'python3 posts.py -m x'" "bash -c 'python3 quiet.py -m x'"
o_pair "the script and -m in a shell script on disk" "bash run.sh" "bash runcalm.sh"
o_pair "the script and -m started by inline code" "python3 -c \"import os; os.system('python3 posts.py -m x')\"" "python3 -c \"import os; os.system('python3 quiet.py -m x')\""
o_pair "the script and -m behind env" "env python3 posts.py -m x" "env python3 quiet.py -m x"
o_pair "the script and -m through a variable" "S=posts.py; python3 \"\$S\" -m x" "S=quiet.py; python3 \"\$S\" -m x"
# The same lines judge every interpreter, and none of them was read with -m after its script.
o_pair "node handed a script with -m after it" "node post.js -m x" "node calm.js -m x"
o_pair "ruby handed a script with -m after it" "ruby post.rb -m x" "ruby calm.rb -m x"
o_pair "perl handed a script with -m after it" "perl post.pl -m x" "perl calm.pl -m x"

# After --, the next word is the script whatever it starts with, and - is the code on its input.
o_run "python3 -- -m quietmod" "$O/dashm"
read_refused "#3539 a script named -m after -- is refused"
o_run "python3 -- -quiet.py quietmod" "$O/dashm"
allowed "#3539 a script named -m after --, where nothing it runs posts, passes"
# Beside that posting file, the word -m where python3 takes it for its own option, or for the value
# of one, is not the file of the same name.
o_run "python3 -W -m quiet.py" "$O/dashm"
allowed "#3539 a script after -W, whose value is the word -m, passes beside a posting file named -m"
o_run "python3 -X -m quiet.py" "$O/dashm"
allowed "#3539 a script after -X, whose value is the word -m, passes beside a posting file named -m"
o_run "python3 -m quietmod" "$O/dashm"
allowed "#3539 a module given by -m passes beside a posting file named -m"
o_pair "a script whose name starts with a dash after --" "python3 -- -post.py" "python3 -- -quiet.py"
o_pair "code on the input by - after --" "python3 -- - <<'EOF'
import posts
EOF" "python3 -- - <<'EOF'
import quiet
EOF"

# Code glued to -c, alone or at the end of a run of letters of any length.
o_pair "code glued to -c" "python3 -c'import posts'" "python3 -c'import quiet'"
o_pair "code glued to -c in double quotes" "python3 -c\"import posts\"" "python3 -c\"import quiet\""
o_pair "code glued to -c after other letters" "python3 -Bc'import posts'" "python3 -Bc'import quiet'"
o_pair "code glued to -c that runs a file it names, a quiet file after it" "python3 -c'import runpy; runpy.run_path(\"posts.py\")' quiet.py" "python3 -c'import runpy; runpy.run_path(\"quiet.py\")' quiet.py"
o_pair "code given by -c after five other letters" "python3 -bBEsuc 'import posts'" "python3 -bBEsuc 'import quiet'"
o_pair "code glued to -c that runs the file it is handed" "python3 -c'import runpy, sys; runpy.run_path(sys.argv[1])' posts.py" "python3 -c'import runpy, sys; runpy.run_path(sys.argv[1])' quiet.py"
o_run "python3 -c'print(1)' posts.py"
refused "#3539 quiet code glued to -c, handed a file that posts, is still refused as it was (the earlier reading is kept)"

# -W and -X take the rest of their word, or the next word, as their value.
o_pair "a script after -Wc, which is -W with the value c" "python3 -Wc posts.py" "python3 -Wc quiet.py"
o_pair "a script after -Xc" "python3 -Xc posts.py" "python3 -Xc quiet.py"
o_pair "a script after -BWc" "python3 -BWc posts.py" "python3 -BWc quiet.py"
o_pair "a script after -BW and its value, a quiet file" "python3 -BW quiet.py posts.py" "python3 -BW ignore quiet.py"
o_pair "a script after -BX and its value, a quiet file" "python3 -BX quiet.py posts.py" "python3 -BX ignore quiet.py"
o_pair "a module after -BW and its value" "python3 -BW ignore -m doc" "python3 -BW ignore -m tic"

# A module glued to -m, whose name of up to four letters ends in c.
o_pair "a module glued to -m whose name ends in c" "python3 -mdoc" "python3 -mtic"
o_pair "that module with a file after it" "python3 -mdoc quiet.py" "python3 -mtic quiet.py"

# A -W value naming a warning class by its module has python3 import that module, from PYTHONPATH.
o_pair "a -W value naming a class in a module that posts" "PYTHONPATH=onpath python3 -W error::warnmod.Loud quiet.py" "PYTHONPATH=onpath python3 -W error::calmwarn.Loud quiet.py"
o_pair "that -W value glued to -W" "PYTHONPATH=onpath python3 -Werror::warnmod.Loud quiet.py" "PYTHONPATH=onpath python3 -Werror::calmwarn.Loud quiet.py"
o_pair "that -W value before code given by -c" "PYTHONPATH=onpath python3 -W error::warnmod.Loud -c 'print(1)'" "PYTHONPATH=onpath python3 -W error::calmwarn.Loud -c 'print(1)'"
o_run "python3 -W error::DeprecationWarning quiet.py"
allowed "#3539 a -W value naming a built in warning passes"
o_run "python3 -W ignore::nosuchmodule3539.Loud quiet.py"
allowed "#3539 a -W value naming a class in a module found nowhere passes"

# The command is spelled again from its words as written, so what the shell fills in, what stands
# before python3 and a redirection are each read as they would be.
o_pair "an option word in quotes" "python3 '-Wc' posts.py" "python3 '-Wc' quiet.py"
o_pair "code glued to -c in one quoted word" "python3 \"-cimport posts\"" "python3 \"-cimport quiet\""
o_pair "a script named through a variable, after -BW and its value" "S=posts.py; python3 -BW x \"\$S\"" "S=quiet.py; python3 -BW x \"\$S\""
o_pair "a script after -Wc with a redirection glued to its target" "python3 -Wc posts.py 2>/dev/null" "python3 -Wc quiet.py 2>/dev/null"
o_pair "a script after -Wc with redirections before and after it" "python3 2>/dev/null -Wc posts.py > out.txt" "python3 2>/dev/null -Wc quiet.py > out.txt"
o_pair "code glued to -c that imports from the command's own PYTHONPATH" "PYTHONPATH=onpath python3 -Bc'import warnmod'" "PYTHONPATH=onpath python3 -Bc'import calmwarn'"
o_pair "the same behind env" "env PYTHONPATH=onpath python3 -Bc'import warnmod'" "env PYTHONPATH=onpath python3 -Bc'import calmwarn'"
o_pair "a script after -Wc inside an if" "if true; then python3 -Wc posts.py; fi" "if true; then python3 -Wc quiet.py; fi"
printf '%s\n' 'python3 -Wc posts.py' > "$O/runw.sh"
printf '%s\n' 'python3 -Wc quiet.py' > "$O/runwcalm.sh"
o_pair "a script after -Wc in a shell script on disk" "bash runw.sh" "bash runwcalm.sh"
# A spelling the gate cannot build is refused as unread where it is typed, and left as it was in a
# script on disk, as an unread feed is.
o_run "python3 '-Wc' \"\$X\""
read_refused "#3539 an option word in quotes before a path the shell fills in is refused as unread"
says "#3539 and that refusal says the gate could not check it" "could not check"
printf '%s\n' "python3 '-Wc' \"\$X\"" > "$O/unread.sh"
o_run "bash unread.sh"
allowed "#3539 the same words in a script on disk are left as they were"

# What python3 does not run stays unread, as before.
o_run "python3 -m quietmod posts.py"
allowed "#3539 a module that runs nothing, handed a file that posts, passes as before"
o_run "python3 -c 'print(1)' -m posts.py"
allowed "#3539 code that runs nothing, with -m and a file that posts after it, passes as before"
o_run "python3 quiet.py -c 'import posts'"
allowed "#3539 a script that runs nothing, with -c and code after it, passes as before"

# An error inside the new reading refuses the call. The control is the same copy on other words.
mkdir -p "$T/failing3539"
cp "$HOOK" "$T/failing3539/slack-drafts-only-gate.sh"
ln -s "$DIR/lib" "$T/failing3539/lib"
cat > "$T/failing3539/slack_drafts_only_gate.py" <<'PY'
import importlib.util, os
spec = importlib.util.spec_from_file_location("gate", os.environ["REAL_GATE_3539"])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
real = gate.Judge.py_cmdline
def failing(self, words, *a, **k):
    if "fails3539" in words:
        raise RuntimeError("made to fail by the suite")
    return real(self, words, *a, **k)
gate.Judge.py_cmdline = failing
gate.main()
PY
run_failing_3539() { # run_failing_3539 <command>: judged by the copy whose reading fails on the word fails3539
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  OUT="$(payload Bash "$(bash_input "$1")" "$O" | REAL_GATE_3539="$DIR/slack_drafts_only_gate.py" bash "$T/failing3539/slack-drafts-only-gate.sh" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
if grep -q 'def py_cmdline' "$DIR/lib/py-file-runs.py"; then
  run_failing_3539 "python3 -Wc quiet.py plain"
  allowed "#3539 the copy made to fail judges a quiet script as the gate does where nothing fails"
  run_failing_3539 "python3 -Wc posts.py plain"
  refused "#3539 and refuses a script that posts as the gate does"
  run_failing_3539 "python3 -Wc quiet.py fails3539"
  refused "#3539 a reading of python3's own options that fails part way is refused"
  says "#3539 and that refusal says the call could not be judged" "could not judge"
else
  check "#3539 the reading of python3's own options is there to be made to fail" "lib/py-file-runs.py defines no py_cmdline, so a command is not read as python3 reads its options"
fi

echo "slack drafts only: input run after -i, a module PYTHONWARNINGS loads, and a script named with a leading dash (claude-config#3600)"

# Measured on main at e4cf5e9919 on 2026-11-25, in this harness, against what python3 3.14.4 and
# 3.9.6, node 22.22.2, perl 5.34.1, ruby 2.6.10, bash 3.2.57, zsh 5.9, dash and ksh themselves ran
# with stand in scripts that only wrote a marker (one run of each shape; the two pythons agree on
# every shape): every command below that runs something that posts was allowed.
#   * `python3 -i quiet.py < posts.py` ran quiet.py and then the lines of posts.py: with -i among
#     its own options, python3 goes on to run its input once the script, the code given by -c or
#     the module given by -m ends, fed from a file, a pipe, a here string or a heredoc. The gate
#     read that input as data the script is handed. -i after the script, -Wi (which is -W with the
#     value i) and PYTHONINSPECT alone ran nothing from the input.
#   * `PYTHONSTARTUP=startup.py python3 -i` ran startup.py, as it did with a file fed on the input;
#     with a script, code or a module to run, python3 left it alone.
#   * `node -i -e 1 < post.js` ran the lines of post.js, with -i or --interactive before or after
#     the code, and `perl -d -e 1 < post.pl` those of post.pl, the debugger reading its commands
#     from the input where there is no terminal. Without -i or -d neither ran its input.
#   * `PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 quiet.py` imported warnmod
#     before quiet.py ran, as the -W option does (#3539): from PYTHONPATH, for each filter of a
#     comma separated list, with spaces around its fields.
#   * `bash -- -sends.sh` and `bash - -sends.sh` ran the file named -sends.sh, as sh, zsh, dash and
#     ksh did; so did `source -- -sends.sh`, `bash < -sends.sh`, `ruby -- -post.rb`, `perl --
#     -post.pl` and `bun -- -post.js`, and a script that runs the file it is handed, handed one.
#     No word starting with a dash was read as a file, and `source -- sends.sh` read the word --
#     for the file, so no file at all.
# What is held: each is refused, in words that name the route, and its twin, the same words where
# nothing that runs posts, passes; a word starting with a dash where the program reads its own
# options is still an option.
H="$T/g3600"
mkdir -p "$H/onpath"
cp "$IP/posts.py" "$H/posts.py"
cp "$IP/quiet.py" "$H/quiet.py"
cp "$IP/quiet.py" "$H/quietmod.py"
cp "$IP/posts.py" "$H/startup3600.py"
cp "$IP/quiet.py" "$H/calmstart3600.py"
cp "$IP/posts.py" "$H/startnoext3600"
cp "$IP/quiet.py" "$H/calmnoext3600"
cp "$IP/posts.py" "$H/-post.py"
cp "$IP/quiet.py" "$H/-quiet.py"
cp "$O/onpath/warnmod.py" "$H/onpath/warnmod.py"
cp "$O/onpath/calmwarn.py" "$H/onpath/calmwarn.py"
cp "$O/onpath/warnmod.py" "$H/herewarn.py"
cp "$O/onpath/calmwarn.py" "$H/herecalm.py"
cp "$O/handed.py" "$H/handed.py"
# Under names no other suite's fixtures use, as sends3539.sh is above.
cp "$IP/post.sh" "$H/sends3600.sh"
cp "$IP/calm.sh" "$H/calm3600.sh"
cp "$IP/post.sh" "$H/-sends3600.sh"
cp "$IP/calm.sh" "$H/-calm3600.sh"
cp "$IP/post.sh" "$H/-x"
printf '%s\n' 'bash -- "$1"' > "$H/runs3600.sh"
printf '%s\n' 'python3 quiet.py' > "$H/runpy3600.sh"
printf '%s\n' 'python3 -i quiet.py < posts.py' > "$H/runi3600.sh"
printf '%s\n' 'python3 -i quiet.py < quiet.py' > "$H/runicalm3600.sh"
for ext in js rb pl; do
  cp "$O/post.$ext" "$H/post.$ext"
  cp "$O/calm.$ext" "$H/calm.$ext"
  cp "$O/post.$ext" "$H/-post.$ext"
  cp "$O/calm.$ext" "$H/-calm.$ext"
done
h_run() { run_at "$1" "${2:-$H}"; }
h_pair() { # h_pair <what> <a command that runs something that posts> <its twin, where nothing it runs posts>
  h_run "$2"
  read_refused "#3600 $1 is refused"
  h_run "$3"
  allowed "#3600 $1, where nothing it runs posts, passes"
}

# python3 given -i runs its input once what it was given to run ends.
h_pair "a script given -i, a file that posts fed on its input" "python3 -i quiet.py < posts.py" "python3 -i quiet.py < quiet.py"
h_run "python3 -i quiet.py < posts.py"
says "#3600 and the refusal names the option" "-i"
says "#3600 and the file" "posts.py"
h_pair "-i last in a run of letters" "python3 -Bi quiet.py < posts.py" "python3 -Bi quiet.py < quiet.py"
h_pair "-i first in a run of letters" "python3 -iB quiet.py < posts.py" "python3 -iB quiet.py < quiet.py"
h_pair "-i after -W and its value" "python3 -W ignore -i quiet.py < posts.py" "python3 -W ignore -i quiet.py < quiet.py"
h_pair "-i before code given by -c" "python3 -i -c 'pass' < posts.py" "python3 -i -c 'pass' < quiet.py"
h_pair "-i in one word with -c" "python3 -ic 'pass' < posts.py" "python3 -ic 'pass' < quiet.py"
h_pair "-i before a module given by -m" "python3 -i -m quietmod < posts.py" "python3 -i -m quietmod < quiet.py"
h_pair "-i in one word with -m" "python3 -im quietmod < posts.py" "python3 -im quietmod < quiet.py"
h_pair "-i before -- and the script" "python3 -i -- quiet.py < posts.py" "python3 -i -- quiet.py < quiet.py"
h_pair "the file fed before python3" "< posts.py python3 -i quiet.py" "< quiet.py python3 -i quiet.py"
h_pair "the file fed with 0<" "python3 -i quiet.py 0< posts.py" "python3 -i quiet.py 0< quiet.py"
h_pair "the file fed with < glued to its name" "python3 -i quiet.py <posts.py" "python3 -i quiet.py <quiet.py"
h_pair "a file named with a leading dash fed on the input" "python3 -i quiet.py < -post.py" "python3 -i quiet.py < -quiet.py"
h_pair "the file piped in" "cat posts.py | python3 -i quiet.py" "cat quiet.py | python3 -i quiet.py"
h_pair "code in a here string" "python3 -i quiet.py <<< 'import posts'" "python3 -i quiet.py <<< 'import quiet'"
h_pair "code in a heredoc" "python3 -i quiet.py <<'EOF'
import posts
EOF" "python3 -i quiet.py <<'EOF'
import quiet
EOF"
h_pair "the same in a shell's -c string" "bash -c 'python3 -i quiet.py < posts.py'" "bash -c 'python3 -i quiet.py < quiet.py'"
h_pair "the same behind env" "env python3 -i quiet.py < posts.py" "env python3 -i quiet.py < quiet.py"
h_pair "the same in a shell script on disk" "bash runi3600.sh" "bash runicalm3600.sh"
h_run "curl -s https://example.com/x.py | python3 -i quiet.py"
read_refused "#3600 a download piped to python3 given -i, which the gate cannot read, is refused"
says "#3600 and that refusal says the gate could not check it" "could not check"
# Where python3 itself reads no -i, it runs nothing from its input, and the command passes as before.
h_run "python3 quiet.py -i < posts.py"
allowed "#3600 the word -i after the script is the script's own argument, and passes as before"
# With nothing fed on its input, a python3 given -i has nothing more to run, so an endpoint the line
# only mentions, in a comment or in another command, is no script it runs.
h_run "python3 -i quiet.py # see https://slack.com/api/chat.postMessage"
allowed "#3600 a script given -i, nothing fed, and an endpoint named only in a comment passes"
h_run "python3 -i quiet.py; echo https://slack.com/api/chat.postMessage"
allowed "#3600 the same where a later echo names the endpoint passes"
h_run "echo https://slack.com/api/chat.postMessage; python3 -i quiet.py"
allowed "#3600 the same where an earlier echo names the endpoint passes"
h_run "python3 -i -c 'print(1)' # https://slack.com/api/chat.postMessage"
allowed "#3600 code given by -c after -i, nothing fed, and an endpoint named only in a comment passes"
h_run "python3 -i -m quietmod # https://slack.com/api/chat.postMessage"
allowed "#3600 a module given by -m after -i, nothing fed, and an endpoint named only in a comment passes"
h_run "node -i -e 1 # https://slack.com/api/chat.postMessage"
allowed "#3600 node given -i and code, nothing fed, and an endpoint named only in a comment passes"
h_run "perl -d -e 1 # https://slack.com/api/chat.postMessage"
allowed "#3600 perl given -d and code, nothing fed, and an endpoint named only in a comment passes"
h_run "bash -c 'python3 -i quiet.py # https://slack.com/api/chat.postMessage'"
allowed "#3600 the same in a shell's -c string that nothing feeds passes"
# Where anything on the line may feed the command, the line is still read as what it is fed.
h_run "echo 'see https://slack.com/api/chat.postMessage' | python3 -i quiet.py"
read_refused "#3600 text naming an endpoint piped to a script given -i is still refused"
h_run "python3 -i quiet.py <<< 'see https://slack.com/api/chat.postMessage'"
read_refused "#3600 a here string naming an endpoint fed to a script given -i is still refused"
h_run "python3 -i quiet.py <<'EOF'
see https://slack.com/api/chat.postMessage
EOF"
read_refused "#3600 a heredoc naming an endpoint fed to a script given -i is still refused"
h_run "echo https://slack.com/api/chat.postMessage | (python3 -i quiet.py)"
read_refused "#3600 an endpoint piped to a subshell that runs a script given -i is still refused"
h_run "echo https://slack.com/api/chat.postMessage | bash -c 'python3 -i quiet.py'"
read_refused "#3600 an endpoint piped to a shell whose -c string runs a script given -i is still refused"
h_run "echo https://slack.com/api/chat.postMessage > >(python3 -i quiet.py)"
read_refused "#3600 an endpoint written to a process substitution that runs a script given -i is still refused"
h_run "coproc python3 -i quiet.py; echo https://slack.com/api/chat.postMessage >&p"
read_refused "#3600 an endpoint written to a coprocess that runs a script given -i is still refused"
h_run "exec <<< 'see https://slack.com/api/chat.postMessage'; python3 -i quiet.py"
read_refused "#3600 an endpoint the shell's own input is replaced with before a script given -i is still refused"
h_run "python3 -i quiet.py 0<&3 # https://slack.com/api/chat.postMessage"
read_refused "#3600 a script given -i whose input is another descriptor is still refused where the line names an endpoint"
h_run "echo https://slack.com/api/chat.postMessage | node -i -e 1"
read_refused "#3600 an endpoint piped to node given -i and code is still refused"
h_run "echo https://slack.com/api/chat.postMessage | perl -d -e 1"
read_refused "#3600 an endpoint piped to perl given -d and code is still refused"
h_run "python3 -i # https://slack.com/api/chat.postMessage"
read_refused "#3600 python3 given -i and nothing to run, which reads its input for its script, is refused as it was"
# A function's body reads what the function's call is fed, which the body does not show. The call
# alone is refused as a check that could not be made, and the call fed a file that posts as a post.
h_run "f() { python3 -i quiet.py; }; f"
read_refused "#3600 a function whose body runs a script given -i, called with nothing fed, is refused"
says "#3600 and that refusal says the gate could not check it" "could not check"
h_run "f() { python3 -i quiet.py; }; f < posts.py"
read_refused "#3600 the same function whose call is fed a file that posts is refused"
says "#3600 and that refusal claims the post" "REFUSED: this command posts"
h_run "f() { python3 -i quiet.py; }; f < quiet.py"
read_refused "#3600 the same function whose call is fed a quiet file is refused"
says "#3600 and that refusal says the gate could not check it, as the call alone" "could not check"
# A program can type into the terminal of a program it started, with no redirection and no pipe on
# the line. A line that names one found to do so is read as before, as what the program given -i
# is fed. Measured with stand ins that only write a marker file (Python 3.14.4): python3 -i ran the
# line zsh 5.9's zpty typed (2026-12-01) and the line screen 4.00.03 typed with `-p 0 -X stuff`
# (2026-12-02).
h_run "zmodload zsh/zpty; zpty w python3 -i quiet.py; zpty -w w 'import urllib.request; urllib.request.urlopen(\"https://slack.com/api/chat.postMessage\", data=b\"x\")'"
read_refused "#3600 code naming an endpoint that zpty types to a script given -i it started is refused"
h_run "zmodload zsh/zpty; zpty w python3 -i quiet.py; zpty -w w 'print(1)'"
allowed "#3600 the same where the typed code names no endpoint passes"
h_run "zmodload zsh/zpty; zpty w python3 -i -c 'print(1)'; zpty -w w 'import urllib.request; urllib.request.urlopen(\"https://slack.com/api/chat.postMessage\", data=b\"x\")'"
read_refused "#3600 the same typed to code given by -c after -i is refused"
h_run "zmodload zsh/zpty; zpty w node -i -e 1; zpty -w w 'fetch(\"https://slack.com/api/chat.postMessage\", {method: \"POST\"})'"
read_refused "#3600 code naming an endpoint that zpty types to node given -i and code is refused"
h_run "zmodload zsh/zpty; zpty w node -i -e 1; zpty -w w 'console.log(1)'"
allowed "#3600 the same typed to node where the code names no endpoint passes"
h_run "zmodload zsh/zpty; zpty w perl -d -e 1; zpty -w w 'system(\"curl -d text=hi https://slack.com/api/chat.postMessage\")'"
read_refused "#3600 code naming an endpoint that zpty types to perl given -d and code is refused"
h_run "screen -dmS s3600 python3 -i quiet.py; screen -S s3600 -p 0 -X stuff 'import urllib.request; urllib.request.urlopen(\"https://slack.com/api/chat.postMessage\", data=b\"x\")'"
read_refused "#3600 code naming an endpoint that screen types to a script given -i it started is refused"
h_run "screen -dmS s3600 python3 -i quiet.py; screen -S s3600 -p 0 -X stuff 'print(1)'"
allowed "#3600 the same typed by screen where the code names no endpoint passes"
# A listed name counts as the shell reads the word, with the quotes and backslashes inside it taken
# out: zsh 5.9 ran `z''pty` as zpty and python3 -i ran the line it typed (measured 2026-12-02 with a
# stand in that only writes a marker file, Python 3.14.4). A name built from a variable is not read.
h_run "zmodload zsh/z''pty; z''pty w python3 -i quiet.py; z''pty -w w 'import urllib.request; urllib.request.urlopen(\"https://slack.com/api/chat.postMessage\", data=b\"x\")'"
read_refused "#3600 the same where zpty is written with an empty pair of quotes inside the name is refused"
h_run "zmodload zsh/z''pty; z''pty w python3 -i quiet.py; z''pty -w w 'print(1)'"
allowed "#3600 that spelling where the typed code names no endpoint passes"
h_run "scr\"\"een -dmS s3600 python3 -i quiet.py; scr\"\"een -S s3600 -p 0 -X stuff 'import urllib.request; urllib.request.urlopen(\"https://slack.com/api/chat.postMessage\", data=b\"x\")'"
read_refused "#3600 screen written with an empty pair of double quotes inside the name is refused"
h_run "zmodload zsh/z\\pty; z\\pty w python3 -i quiet.py; z\\pty -w w 'import urllib.request; urllib.request.urlopen(\"https://slack.com/api/chat.postMessage\", data=b\"x\")'"
read_refused "#3600 zpty written with a backslash inside the name is refused"
h_run "zmodload zsh/zpt\\
y; zpt\\
y w python3 -i quiet.py; zpt\\
y -w w 'import urllib.request; urllib.request.urlopen(\"https://slack.com/api/chat.postMessage\", data=b\"x\")'"
read_refused "#3600 zpty written with a backslash and a line break inside the name is refused"
h_run "zmodload zsh/\$'zpt'y; \$'zpt'y w python3 -i quiet.py; \$'zpt'y -w w 'import urllib.request; urllib.request.urlopen(\"https://slack.com/api/chat.postMessage\", data=b\"x\")'"
read_refused "#3600 zpty written with part of the name in dollar quotes is refused"
h_run "python3 -i quiet.py # see the scr'eenshot at https://slack.com/api/chat.postMessage"
allowed "#3600 a longer word that only starts with a listed name once its quote is taken out passes"
# The input copied from another descriptor with 0>&, which holds no < (zsh opens one with sysopen,
# with no redirection at all), is read as 0<& is above.
h_run "python3 -i quiet.py 0>&3 # https://slack.com/api/chat.postMessage"
read_refused "#3600 a script given -i whose input is copied from another descriptor with 0>& is refused where the line names an endpoint"
h_run "python3 -i quiet.py 0>&3"
allowed "#3600 the same where the line names no endpoint passes"
h_run "exec 0>&3; python3 -i quiet.py # https://slack.com/api/chat.postMessage"
read_refused "#3600 the same where exec copies the descriptor onto the shell's own input is refused"
h_run "python3 -i quiet.py 0>&- # https://slack.com/api/chat.postMessage"
allowed "#3600 a script given -i whose input is closed with 0>&- is fed nothing, and passes"
h_run "python3 -i quiet.py 0>& - # https://slack.com/api/chat.postMessage"
allowed "#3600 the input closed with a blank before the dash is fed nothing too, and passes"
h_run "python3 -i quiet.py # the scr\$een grab is at https://slack.com/api/chat.postMessage"
allowed "#3600 a listed name holding a dollar that is no dollar quote is built from a variable, which is not read, and passes"
h_run "echo 'scr
een'; python3 -i quiet.py # https://slack.com/api/chat.postMessage"
allowed "#3600 a listed name split by a line break and no backslash is two words, and passes"
h_run "python3 -i quiet.py 10>&3 # https://slack.com/api/chat.postMessage"
allowed "#3600 descriptor 10 copied from another is not the input, and passes"
h_run "python3 -i quiet.py 2>&1 # https://slack.com/api/chat.postMessage"
allowed "#3600 the errors copied onto the output are not the input, and pass"
h_run "python3 -i quiet.py 0>& 3 # https://slack.com/api/chat.postMessage"
read_refused "#3600 the input copied with a blank between 0>& and the descriptor is refused"
h_run "fd=3; python3 -i quiet.py 0>&\$fd # https://slack.com/api/chat.postMessage"
read_refused "#3600 the input copied from a descriptor held in a variable is refused"
h_run "python3 -i quiet.py 2>&1 # see the screenshot at https://slack.com/api/chat.postMessage"
allowed "#3600 a longer word that starts with the listed name screen is not that name, and passes"
h_run "python3 -i quiet.py # see the sysopenmode notes at https://slack.com/api/chat.postMessage"
allowed "#3600 a longer word that starts with the listed name sysopen is not that name, and passes"
h_run "zmodload zsh/z\$'p'ty; z\$'p'ty w python3 -i quiet.py; z\$'p'ty -w w 'import urllib.request; urllib.request.urlopen(\"https://slack.com/api/chat.postMessage\", data=b\"x\")'"
read_refused "#3600 zpty written with a letter of the name in dollar quotes is refused"
h_run "python3 -i quiet.py # see the zpty's notes at https://slack.com/api/chat.postMessage"
read_refused "#3600 a listed name with a quote straight after it is read as written too, and stays refused"
# The list's two operators, 0>& and >(, are not made by taking quotes out: a quote keeps its
# character out of the operator, so `echo "exit 0">&2` moves echo's output and copies nothing onto
# the input. Measured 2026-12-02 with stand ins that only write a marker file (zsh 5.9, bash 3.2,
# Python 3.14.4): python3 -i ran nothing it was fed after any shape below.
h_run "python3 -i quiet.py; echo \"usage: \$0\">&2 # https://slack.com/api/chat.postMessage"
allowed "#3600 a quoted word ending in 0 in front of >&2 on a later echo copies nothing onto the input, and passes"
h_run "echo \"see https://slack.com/api/chat.postMessage\"; python3 -i quiet.py; echo \"failures: 0\">&2"
allowed "#3600 the same where an earlier echo names the endpoint passes"
h_run "python3 -i quiet.py; echo 'exit 0'>&2 # https://slack.com/api/chat.postMessage"
allowed "#3600 the same with the word in single quotes passes"
h_run "python3 -i quiet.py; echo \"it's 0\">&2 # https://slack.com/api/chat.postMessage"
allowed "#3600 the same with a quote character inside the quoted word passes"
h_run "python3 -i quiet.py; echo cost\$'0'>&2 # https://slack.com/api/chat.postMessage"
allowed "#3600 the same where the 0 stands in dollar quotes passes"
h_run "python3 -i -c 'print(1)'; echo \"0\">&2 # https://slack.com/api/chat.postMessage"
allowed "#3600 the same after code given by -c after -i passes"
h_run "node -i -e 1; echo \"0\">&2 # https://slack.com/api/chat.postMessage"
allowed "#3600 the same after node given -i and code passes"
h_run "perl -d -e 1; echo \"0\">&2 # https://slack.com/api/chat.postMessage"
allowed "#3600 the same after perl given -d and code passes"
h_run "python3 -i quiet.py '0'>&3 # https://slack.com/api/chat.postMessage"
allowed "#3600 a quoted 0 in front of >&3 is an argument beside the output copied, and passes"
h_run "python3 -i quiet.py 0'>'&3 # https://slack.com/api/chat.postMessage"
allowed "#3600 0>&3 with its > in quotes is no redirection, and passes"
h_run "python3 -i quiet.py; grep -c 'a>\\(b' notes.txt # https://slack.com/api/chat.postMessage"
allowed "#3600 a quoted pattern holding > and a backslashed bracket is no process substitution, and passes"
h_run "python3 -i quiet.py; echo 'x=>'\"(y)\" # https://slack.com/api/chat.postMessage"
allowed "#3600 two quoted words that meet as > and a bracket are no process substitution, and pass"
# A backslash and line break is joined before the operator is read: bash 3.2 copied the descriptor
# onto the input and python3 -i ran what it held (zsh 5.9 did not), so that much is still taken out.
h_run "python3 -i quiet.py 0\\
>&3 # https://slack.com/api/chat.postMessage"
read_refused "#3600 0>& written with a backslash and a line break inside it is refused"
# A quoted operator becomes a real one where the shell reads the text a second time. On a line
# that holds a word found to make it do so (SH_READS_AGAIN) the operators are looked for with all
# the quoting taken out, as the names are. Each shape below measured the same day with the same
# stand ins: python3 -i ran what descriptor 3 held (the aliases and the functions table in zsh only).
h_run "eval exec 0\\>\\&3; python3 -i quiet.py # https://slack.com/api/chat.postMessage"
read_refused "#3600 eval handed exec and a backslashed 0>&3, then a script given -i, is refused where the line names an endpoint"
h_run "eval exec 0\\>\\&3; python3 -i quiet.py"
allowed "#3600 the same where the line names no endpoint passes"
h_run "e''val exec 0\\>\\&3; python3 -i quiet.py # https://slack.com/api/chat.postMessage"
read_refused "#3600 the same with eval written with an empty pair of quotes inside it is refused"
h_run "r=0\\>\\&3; eval \"python3 -i quiet.py \$r\" # https://slack.com/api/chat.postMessage"
read_refused "#3600 a backslashed 0>&3 held in a variable that eval is handed is refused"
h_run "alias -g ZZR=0\\>\\&3
python3 -i quiet.py ZZR # https://slack.com/api/chat.postMessage"
read_refused "#3600 a backslashed 0>&3 held in a zsh global alias is refused"
h_run "aliases[zzx]=exec\\ 0\\>\\&3
zzx
python3 -i quiet.py # https://slack.com/api/chat.postMessage"
read_refused "#3600 the same set through zsh's aliases table is refused"
h_run "trap exec\\ 0\\>\\&3 USR1; kill -USR1 \$\$; python3 -i quiet.py # https://slack.com/api/chat.postMessage"
read_refused "#3600 a trap handed exec and a backslashed 0>&3 is refused"
h_run "echo exec 0\\>\\&3 > calm3600.sh; . ./calm3600.sh; python3 -i quiet.py # https://slack.com/api/chat.postMessage"
read_refused "#3600 a backslashed 0>&3 echoed into a file the dot command then reads is refused"
says "#3600 and that refusal is the one for a script the command itself wrote" "is written earlier in this command"
h_run "echo exec 0\\>\\&3 > calm3600.sh; source ./calm3600.sh; python3 -i quiet.py # https://slack.com/api/chat.postMessage"
read_refused "#3600 the same read with the word source is refused"
says "#3600 and that refusal is the one for a script the command itself wrote too" "is written earlier in this command"
h_run "functions[zzf]=exec\\ 0\\>\\&3; zzf; python3 -i quiet.py # https://slack.com/api/chat.postMessage"
read_refused "#3600 a backslashed 0>&3 put in zsh's functions table is refused"
h_run "emulate zsh -c exec\\ 0\\>\\&3; python3 -i quiet.py # https://slack.com/api/chat.postMessage"
read_refused "#3600 zsh's emulate -c handed exec and a backslashed 0>&3 is refused"
# What that costs: a harmless quoted word in front of >&2 stays refused on a line that holds one
# of those words, though nothing is fed.
h_run "source ./calm3600.sh; python3 -i quiet.py; echo \"exit 0\">&2 # https://slack.com/api/chat.postMessage"
read_refused "#3600 a quoted word ending in 0 in front of >&2 stays refused on a line that holds the word source"
h_run ". ./calm3600.sh; python3 -i quiet.py; echo \"exit 0\">&2 # https://slack.com/api/chat.postMessage"
read_refused "#3600 a quoted word ending in 0 in front of >&2 stays refused on a line that holds the dot command"
h_run "python3 -i quiet.py; echo \"exit 0\">&2 # see ./notes.md at https://slack.com/api/chat.postMessage"
allowed "#3600 a dot that starts a path is not the dot command, and the quoted word in front of >&2 passes"
h_run "source ./calm3600.sh; python3 -i quiet.py; echo \"exit 0\">&2"
allowed "#3600 the same where the line names no endpoint passes"
h_run "python3 -i quiet.py; echo \"exit 0\">&2 # see the evaluation notes at https://slack.com/api/chat.postMessage"
allowed "#3600 a longer word that starts with eval is not that word, and the quoted word in front of >&2 passes"
h_run "zmodload zsh/system; sysopen -r -u 0 posts.py; python3 -i quiet.py # https://slack.com/api/chat.postMessage"
read_refused "#3600 a script given -i after zsh's sysopen, which can open a file as the shell's input, is refused where the line names an endpoint"
h_run "zmodload zsh/system; sysopen -r -u 0 calmstart3600.py; python3 -i quiet.py"
allowed "#3600 the same where the line names no endpoint passes"
# A line of a script on disk is read as before too: its commands read what the command that runs
# the script is fed, which the line does not show.
printf '%s\n' 'python3 -i quiet.py # see https://slack.com/api/chat.postMessage' > "$H/runinote3600.sh"
h_run "bash runinote3600.sh < posts.py"
read_refused "#3600 a script on disk whose line runs a script given -i and names an endpoint is still refused"
h_run "python3 -Wi quiet.py < posts.py"
allowed "#3600 -Wi is -W with the value i, and passes as before"
h_run "python3 -c 'pass' -i < posts.py"
allowed "#3600 the word -i after code given by -c is that code's argument, and passes as before"
h_run "python3 quiet.py < posts.py"
allowed "#3600 a script given no -i runs nothing from its input, and passes as before"
h_run "PYTHONINSPECT=1 python3 quiet.py < posts.py"
allowed "#3600 PYTHONINSPECT alone, which ran nothing from a file fed on the input, passes as before"

# The file PYTHONSTARTUP names, which python3 runs first when it is given -i and nothing else to run.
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

# node given -i with code, and perl given -d, run their input after it.
h_pair "node given -i and code by -e" "node -i -e '1' < post.js" "node -i -e '1' < calm.js"
h_run "node -i -e '1' < post.js"
says "#3600 and the refusal names the file" "post.js"
h_pair "node given -i after the code" "node -e '1' -i < post.js" "node -e '1' -i < calm.js"
h_pair "node given --interactive" "node --interactive -e '1' < post.js" "node --interactive -e '1' < calm.js"
h_pair "node given -i and code by -p" "node -i -p '1' < post.js" "node -i -p '1' < calm.js"
h_pair "a file piped to node given -i" "cat post.js | node -i -e '1'" "cat calm.js | node -i -e '1'"
h_run "node -e '1' < post.js"
allowed "#3600 node given code and no -i runs nothing from its input, and passes as before"
h_pair "perl given -d and code by -e" "perl -d -e 1 < post.pl" "perl -d -e 1 < calm.pl"
h_pair "perl given -d in one word with -e" "perl -de 1 < post.pl" "perl -de 1 < calm.pl"
h_run "perl -e 1 < post.pl"
allowed "#3600 perl given code and no -d runs nothing from its input, and passes as before"

# PYTHONWARNINGS names a warning class by its module as -W does, and python3 imports that module.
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
# Either variable in front of a program that is no interpreter, shell or script: any program can
# start python3, and a command naming none of those was never handed to the gate at all.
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
# NAME+=value in front of a command is an assignment made for that command, as NAME=value is.
h_pair "PYTHONWARNINGS added to with += in front of python3" "PYTHONPATH=onpath PYTHONWARNINGS+=error::warnmod.Loud python3 quiet.py" "PYTHONPATH=onpath PYTHONWARNINGS+=error::calmwarn.Loud python3 quiet.py"
h_pair "that += exported first" "export PYTHONPATH=onpath PYTHONWARNINGS+=,error::warnmod.Loud; python3 quiet.py" "export PYTHONPATH=onpath PYTHONWARNINGS+=,error::calmwarn.Loud; python3 quiet.py"
h_pair "that += as an assignment, then exported" "PYTHONPATH=onpath; PYTHONWARNINGS+=error::warnmod.Loud; export PYTHONPATH PYTHONWARNINGS; python3 quiet.py" "PYTHONPATH=onpath; PYTHONWARNINGS+=error::calmwarn.Loud; export PYTHONPATH PYTHONWARNINGS; python3 quiet.py"
h_pair "that += before a shell's -c string" "PYTHONPATH=onpath PYTHONWARNINGS+=error::warnmod.Loud bash -c 'python3 quiet.py'" "PYTHONPATH=onpath PYTHONWARNINGS+=error::calmwarn.Loud bash -c 'python3 quiet.py'"
h_pair "that += in front of a console script" "PYTHONPATH=onpath PYTHONWARNINGS+=error::warnmod.Loud mytool3600 go" "PYTHONPATH=onpath PYTHONWARNINGS+=error::calmwarn.Loud mytool3600 go"
h_pair "PYTHONWARNINGS after a word that adds to another variable" "X3600+=1 PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud python3 quiet.py" "X3600+=1 PYTHONPATH=onpath PYTHONWARNINGS=error::calmwarn.Loud python3 quiet.py"
h_pair "PYTHONPATH added to with +=, before PYTHONWARNINGS" "PYTHONPATH+=:onpath PYTHONWARNINGS=error::warnmod.Loud python3 quiet.py" "PYTHONPATH+=:onpath PYTHONWARNINGS=error::calmwarn.Loud python3 quiet.py"
h_pair "PYTHONSTARTUP added to with +=" "PYTHONSTARTUP+=startup3600.py python3 -i" "PYTHONSTARTUP+=calmstart3600.py python3 -i"

# A script whose name starts with a dash, where the program reads no more options of its own.
h_pair "a shell script named with a leading dash after --" "bash -- -sends3600.sh" "bash -- -calm3600.sh"
h_run "bash -- -sends3600.sh"
says "#3600 and the refusal names the script" "-sends3600.sh"
h_pair "that script after a lone dash, which ends a shell's options too" "bash - -sends3600.sh" "bash - -calm3600.sh"
h_pair "that script after an option and --" "bash -e -- -sends3600.sh" "bash -e -- -calm3600.sh"
h_pair "that script handed to sh" "sh -- -sends3600.sh" "sh -- -calm3600.sh"
h_pair "that script handed to sh after a lone dash" "sh - -sends3600.sh" "sh - -calm3600.sh"
h_pair "that script handed to zsh" "zsh -- -sends3600.sh" "zsh -- -calm3600.sh"
h_pair "that script handed to dash" "dash -- -sends3600.sh" "dash -- -calm3600.sh"
h_pair "that script handed to ksh" "ksh -- -sends3600.sh" "ksh -- -calm3600.sh"
h_pair "that script in quotes" "bash -- '-sends3600.sh'" "bash -- '-calm3600.sh'"
h_pair "that script through a variable" "F=-sends3600.sh; bash -- \"\$F\"" "F=-calm3600.sh; bash -- \"\$F\""
h_pair "that script with a quiet file after it" "bash -- -sends3600.sh calm3600.sh" "bash -- -calm3600.sh calm3600.sh"
h_pair "that script in a shell's -c string" "bash -c 'bash -- -sends3600.sh'" "bash -c 'bash -- -calm3600.sh'"
h_pair "that script behind env" "env bash -- -sends3600.sh" "env bash -- -calm3600.sh"
h_pair "that script fed on a shell's input" "bash < -sends3600.sh" "bash < -calm3600.sh"
h_pair "that script fed with < glued to its name" "bash <-sends3600.sh" "bash <-calm3600.sh"
h_pair "that script sourced after --" "source -- -sends3600.sh" "source -- -calm3600.sh"
h_pair "that script sourced with a dot after --" ". -- -sends3600.sh" ". -- -calm3600.sh"
h_pair "a script of any name sourced after --" "source -- sends3600.sh" "source -- calm3600.sh"
h_pair "a script of any name sourced with a dot after --" ". -- sends3600.sh" ". -- calm3600.sh"
h_pair "a shell script that runs the file it is handed, handed one named with a dash" "bash runs3600.sh -sends3600.sh" "bash runs3600.sh -calm3600.sh"
h_pair "the same script run by its path" "./runs3600.sh -sends3600.sh" "./runs3600.sh -calm3600.sh"
h_pair "a Python script that runs the file it is handed, handed one named with a dash" "python3 handed.py -post.py" "python3 handed.py -quiet.py"
# A word after the script that starts with a dash belongs to the script, not to the interpreter, so
# it names a file the script is handed, read as one wherever the gate cannot tell what the script
# does with it.
h_pair "a Python script named through a variable, handed one named with a dash" "S=quiet.py; python3 \"\$S\" -post.py" "S=quiet.py; python3 \"\$S\" -quiet.py"
h_pair "code in a heredoc that hands a shell its file, handed one named with a dash" "python3 - calm3600.sh -sends3600.sh <<'EOF'
import subprocess, sys
subprocess.run(['bash', sys.argv[1]])
EOF" "python3 - calm3600.sh -calm3600.sh <<'EOF'
import subprocess, sys
subprocess.run(['bash', sys.argv[1]])
EOF"
h_pair "a ruby script handed a file named with a leading dash" "ruby calm.rb -post.rb" "ruby calm.rb -calm.rb"
h_pair "a perl script handed a file named with a leading dash" "perl calm.pl -post.pl" "perl calm.pl -calm.pl"
h_pair "a ruby script named with a leading dash after --" "ruby -- -post.rb" "ruby -- -calm.rb"
h_pair "a perl script named with a leading dash after --" "perl -- -post.pl" "perl -- -calm.pl"
h_pair "a script named with a leading dash handed to bun after --" "bun -- -post.js" "bun -- -calm.js"
h_pair "the same handed to bun run" "bun run -- -post.js" "bun run -- -calm.js"
h_pair "the same handed to deno run" "deno run -- -post.js" "deno run -- -calm.js"
h_pair "the same handed to node" "node -- -post.js" "node -- -calm.js"
# A word starting with a dash where the program still reads its own options is an option, whatever
# file shares its name; after the script it is the script's argument, read as a file it is handed.
h_run "bash -x calm3600.sh"
allowed "#3600 an option before the script is not read as the file of the same name"
h_run "bash calm3600.sh -x"
allowed "#3600 a file named with a dash, handed to a script that runs nothing, passes"
h_run "bash runs3600.sh -x"
read_refused "#3600 the same file handed to a script that runs what it is handed is refused"
# A file named -- or - is a file like any other where the program reads no more options. Measured
# with stand in scripts that only wrote a marker: bash, sh, zsh, dash and ksh ran the file named -
# after -- and after a lone dash, bash and zsh the file named --, and ruby and perl one named --
# after --; ruby, perl, node and python3 read their input for a lone dash and ran no such file.
mkdir -p "$H/dd3600" "$H/ddcalm3600"
cp "$IP/post.sh" "$H/dd3600/--"
cp "$IP/post.sh" "$H/dd3600/-"
cp "$IP/calm.sh" "$H/ddcalm3600/--"
cp "$IP/calm.sh" "$H/ddcalm3600/-"
h_pair "a shell script named -- after --" "cd dd3600 && bash -- --" "cd ddcalm3600 && bash -- --"
h_pair "the script named -- handed to sh" "cd dd3600 && sh -- --" "cd ddcalm3600 && sh -- --"
h_pair "the script named -- handed to zsh" "cd dd3600 && zsh -- --" "cd ddcalm3600 && zsh -- --"
h_pair "the script named -- after a lone dash" "cd dd3600 && bash - --" "cd ddcalm3600 && bash - --"
h_pair "the script named -- after an option and --" "cd dd3600 && bash -x -- --" "cd ddcalm3600 && bash -x -- --"
h_pair "the script named -- with a word after it" "cd dd3600 && bash -- -- arg" "cd ddcalm3600 && bash -- -- arg"
h_pair "the script named -- fed on a shell's input" "cd dd3600 && bash < --" "cd ddcalm3600 && bash < --"
h_run "ruby -- --" "$H/dd3600"
read_refused "#3600 a script named -- handed to ruby after -- is refused"
h_run "ruby -- --" "$H/ddcalm3600"
allowed "#3600 a script named -- handed to ruby after --, where nothing it runs posts, passes"
h_pair "a shell script named - after --" "cd dd3600 && bash -- -" "cd ddcalm3600 && bash -- -"
h_pair "the script named - after a lone dash" "cd dd3600 && bash - -" "cd ddcalm3600 && bash - -"
h_pair "the script named -- sourced after --" "cd dd3600 && source -- --" "cd ddcalm3600 && source -- --"
h_pair "the script named -- handed to python3 after --" "cd dd3600 && python3 -- --" "cd ddcalm3600 && python3 -- --"
h_pair "the script named -- run by its path" "cd dd3600 && bash ./--" "cd ddcalm3600 && bash ./--"
h_pair "the script named - fed on a shell's input" "cd dd3600 && bash < -" "cd ddcalm3600 && bash < -"
h_run "cd dd3600 && python3 -- - <<'EOF'
print(1)
EOF"
allowed "#3600 a lone dash after -- is python3's input, and the file named - beside it is not read"
# A file named with a leading dash, given by a pattern the shell fills in before the program starts
# (measured with stand in scripts: bash and zsh ran the file each of these names). It is read as
# the same pattern is with no dash in front, and a sourced file given by a pattern is read too.
h_pair "a dash named script given by a pattern after --" "bash -- -send*.sh" "bash -- -cal*.sh"
h_pair "that pattern after a lone dash" "bash - -send*.sh" "bash - -cal*.sh"
h_pair "that pattern handed to sh" "sh -- -send*.sh" "sh -- -cal*.sh"
h_pair "that pattern sourced after --" "source -- -send*.sh" "source -- -cal*.sh"
h_pair "that pattern fed on a shell's input" "bash < -send*.sh" "bash < -cal*.sh"
h_pair "a dash named Python script given by a pattern after --" "python3 -- -pos*.py" "python3 -- -quie*.py"
h_pair "a dash named ruby script given by a pattern after --" "ruby -- -pos*.rb" "ruby -- -cal*.rb"
h_pair "the pattern spelled with a question mark" "bash -- -sends3600.s?" "bash -- -calm3600.s?"
h_pair "the pattern spelled with a bracket" "bash -- -sends3600.s[h]" "bash -- -calm3600.s[h]"
h_pair "the pattern spelled with braces" "bash -- -sends3600.{sh,sh}" "bash -- -calm3600.{sh,sh}"
h_pair "a dash named file given by a pattern to a script that runs what it is handed" "bash runs3600.sh -send*.sh" "bash runs3600.sh -cal*.sh"
h_pair "a script of any name sourced by a pattern" "source send*3600.sh" "source cal*3600.sh"
h_pair "the same sourced with a dot" ". send*3600.sh" ". cal*3600.sh"
h_run "bash -- '-send*.sh'"
allowed "#3600 that pattern in quotes, which the shell hands on as written, names no file and passes"
h_run "bash -send*.sh calm3600.sh"
allowed "#3600 that pattern where the shell still reads its options is not read as a file"
# zsh's source takes no option, so a first word that starts with a dash is the file there, and a
# pattern in that place is filled in like any other (measured with stand in scripts: zsh ran the
# file the pattern names, and bash refused the word as an option).
h_pair "a dash named script sourced by a pattern with no -- in front" "source -send*.sh" "source -cal*.sh"
h_pair "that pattern with no -- sourced with a dot" ". -send*.sh" ". -cal*.sh"
h_pair "the sourced pattern spelled with a question mark" "source -sends3600.s?" "source -calm3600.s?"
h_pair "the sourced pattern spelled with a bracket" "source -sends3600.s[h]" "source -calm3600.s[h]"
h_pair "the sourced pattern spelled with braces" "source -sends3600.{sh,sh}" "source -calm3600.{sh,sh}"
h_pair "the question mark spelling sourced with a dot" ". -sends3600.s?" ". -calm3600.s?"
h_pair "the bracket spelling sourced with a dot" ". -sends3600.s[h]" ". -calm3600.s[h]"
h_pair "the braces spelling sourced with a dot" ". -sends3600.{sh,sh}" ". -calm3600.{sh,sh}"
mkdir -p "$H/sub3600" "$H/subcalm3600"
cp "$IP/post.sh" "$H/sub3600/-go.sh"
cp "$IP/calm.sh" "$H/subcalm3600/-go.sh"
h_pair "that pattern sourced in a folder the command moves to" "cd sub3600 && source -g*.sh" "cd subcalm3600 && source -g*.sh"
h_run "source '-send*.sh'"
allowed "#3600 that sourced pattern in quotes, which the shell hands on as written, names no file and passes"
# The folder a dash named pattern is filled in from is the one the command runs in, here one the
# command moves to from a folder that holds no name starting with a dash.
h_run "cd g3600/sub3600 && bash -- -g*.sh" "$T"
read_refused "#3600 a dash named pattern after a cd, from a folder with no dash named file, is refused"
h_run "cd g3600/subcalm3600 && bash -- -g*.sh" "$T"
allowed "#3600 a dash named pattern after a cd, where nothing it runs posts, passes"
# zsh feeds a program every file a pattern after < matches, one after the other (measured with
# stand in scripts; bash stops at more than one match), so each match is read, wherever among them
# the file that posts stands.
mkdir -p "$H/fed2a3600" "$H/fed2b3600" "$H/fed2calm3600" "$H/fed3a3600" "$H/fed3b3600" "$H/fed3c3600" "$H/fed3calm3600"
for f in fed2a3600/-a fed2b3600/-b fed3a3600/-a fed3b3600/-b fed3c3600/-c; do
  cp "$IP/post.sh" "$H/$f.sh"
done
for f in fed2a3600/-b fed2b3600/-a fed2calm3600/-a fed2calm3600/-b fed3a3600/-b fed3a3600/-c fed3b3600/-a \
    fed3b3600/-c fed3c3600/-a fed3c3600/-b fed3calm3600/-a fed3calm3600/-b fed3calm3600/-c; do
  cp "$IP/calm.sh" "$H/$f.sh"
done
h_pair "a dash named pattern fed on a shell's input that matches two files, the first of which posts" "cd fed2a3600 && bash < -?.sh" "cd fed2calm3600 && bash < -?.sh"
h_pair "that fed pattern where the second of two matches posts" "cd fed2b3600 && bash < -?.sh" "cd fed2calm3600 && bash < -?.sh"
h_pair "a fed pattern that matches three files, the first of which posts" "cd fed3a3600 && bash < -?.sh" "cd fed3calm3600 && bash < -?.sh"
h_pair "that fed pattern where the middle match of three posts" "cd fed3b3600 && bash < -?.sh" "cd fed3calm3600 && bash < -?.sh"
h_pair "that fed pattern where the last match of three posts" "cd fed3c3600 && bash < -?.sh" "cd fed3calm3600 && bash < -?.sh"
h_pair "the fed pattern spelled with a bracket" "cd fed2b3600 && bash < -[ab].sh" "cd fed2calm3600 && bash < -[ab].sh"
h_pair "the fed pattern spelled with braces" "cd fed2b3600 && bash < -{a,b}.sh" "cd fed2calm3600 && bash < -{a,b}.sh"
h_pair "the fed pattern spelled with a star, handed to zsh" "cd fed3c3600 && zsh < -*.sh" "cd fed3calm3600 && zsh < -*.sh"
h_pair "the fed pattern handed to sh" "cd fed2b3600 && sh < -?.sh" "cd fed2calm3600 && sh < -?.sh"
h_pair "the fed pattern after 0<" "cd fed3b3600 && bash 0< -?.sh" "cd fed3calm3600 && bash 0< -?.sh"
# With no dash in the names, the first match was read as fed and the second as the script, so a
# third was an argument and went unread.
mkdir -p "$H/fed3n3600" "$H/fed3ncalm3600"
cp "$IP/calm.sh" "$H/fed3n3600/a.sh"
cp "$IP/calm.sh" "$H/fed3n3600/b.sh"
cp "$IP/post.sh" "$H/fed3n3600/c.sh"
for f in a b c; do
  cp "$IP/calm.sh" "$H/fed3ncalm3600/$f.sh"
done
h_pair "a fed pattern with no dash in it, where the last match of three posts" "cd fed3n3600 && bash < ?.sh" "cd fed3ncalm3600 && bash < ?.sh"
h_run "cd fed3n3600 && wc -l < ?.sh"
allowed "#3600 that pattern fed to a program that runs nothing from its input passes"
# A pattern glued to the < is filled in as one written apart from it is: zsh fed the program every
# match, and bash the file where there is one match (measured with stand in scripts).
h_pair "a fed pattern glued to the <, where the last match of three posts" "cd fed3n3600 && bash <?.sh" "cd fed3ncalm3600 && bash <?.sh"
h_pair "a dash named fed pattern glued to the <" "cd fed3c3600 && bash <-?.sh" "cd fed3calm3600 && bash <-?.sh"
h_pair "that glued pattern where the middle match of three posts" "cd fed3b3600 && bash <-?.sh" "cd fed3calm3600 && bash <-?.sh"
h_pair "that glued pattern where the first match of three posts" "cd fed3a3600 && bash <-?.sh" "cd fed3calm3600 && bash <-?.sh"
h_pair "the glued pattern after 0<" "cd fed3c3600 && bash 0<-?.sh" "cd fed3calm3600 && bash 0<-?.sh"
h_pair "the glued pattern with no space before the < either" "cd fed3n3600 && bash<?.sh" "cd fed3ncalm3600 && bash<?.sh"
h_pair "a glued pattern that matches one file" "cd fed3c3600 && bash <-[c].sh" "cd fed3calm3600 && bash <-[c].sh"
h_pair "the glued pattern spelled with braces" "cd fed3n3600 && bash <{c,a}.sh" "cd fed3ncalm3600 && bash <{c,a}.sh"
h_pair "the glued pattern with a folder in it" "bash <fed3n3600/?.sh" "bash <fed3ncalm3600/?.sh"
h_pair "the glued pattern after another redirection" "cd fed3n3600 && bash 2>/dev/null <?.sh" "cd fed3ncalm3600 && bash 2>/dev/null <?.sh"
h_pair "the glued pattern fed to a shell behind env" "cd fed3n3600 && env bash <?.sh" "cd fed3ncalm3600 && env bash <?.sh"
printf '%s\n' 'cd fed3n3600 && bash <?.sh' > "$H/runfedg3600.sh"
printf '%s\n' 'cd fed3ncalm3600 && bash <?.sh' > "$H/runfedgcalm3600.sh"
h_pair "the glued pattern in a shell script on disk" "zsh runfedg3600.sh" "zsh runfedgcalm3600.sh"
for ext in py js pl rb; do
  mkdir -p "$H/fed${ext}3600" "$H/fed${ext}calm3600"
  post="$H/post.$ext"
  calm="$H/calm.$ext"
  if [ "$ext" = py ]; then
    post="$H/posts.py"
    calm="$H/quiet.py"
  fi
  for f in a b c; do
    cp "$calm" "$H/fed${ext}calm3600/$f.$ext"
    cp "$calm" "$H/fed${ext}3600/$f.$ext"
  done
  cp "$post" "$H/fed${ext}3600/c.$ext"
done
h_run "python3 <?.py" "$H/fedpy3600"
read_refused "#3600 a glued pattern fed to python3, where the last match of three posts, is refused"
h_run "python3 <?.py" "$H/fedpycalm3600"
allowed "#3600 a glued pattern fed to python3, where nothing it runs posts, passes"
h_run "node <?.js" "$H/fedjs3600"
read_refused "#3600 a glued pattern fed to node, where the last match of three posts, is refused"
h_run "node <?.js" "$H/fedjscalm3600"
allowed "#3600 a glued pattern fed to node, where nothing it runs posts, passes"
h_run "perl <?.pl" "$H/fedpl3600"
read_refused "#3600 a glued pattern fed to perl, where the last match of three posts, is refused"
h_run "perl <?.pl" "$H/fedplcalm3600"
allowed "#3600 a glued pattern fed to perl, where nothing it runs posts, passes"
h_run "ruby <?.rb" "$H/fedrb3600"
read_refused "#3600 a glued pattern fed to ruby, where the last match of three posts, is refused"
h_run "ruby <?.rb" "$H/fedrbcalm3600"
allowed "#3600 a glued pattern fed to ruby, where nothing it runs posts, passes"
# A word that ends in a digit keeps its digits, so `python3<?.py` is python3 fed the pattern and
# `a2<?.sh` the word a2 and then the pattern, never descriptor 3 or 2.
h_run "python3<?.py" "$H/fedpy3600"
read_refused "#3600 a pattern glued to the < straight after python3, a name that ends in a digit, is refused"
h_run "python3<?.py" "$H/fedpycalm3600"
allowed "#3600 the same pattern, where nothing it runs posts, passes"
h_pair "a pattern glued to the < straight after a word of bash -s that ends in a digit" "cd fed3n3600 && bash -s -- a2<?.sh" "cd fed3ncalm3600 && bash -s -- a2<?.sh"
# What is not a pattern fed on the input stays as it was, in a folder where the first match posts:
# a pattern in quotes names no file, a here string and a heredoc's end word are text, a process
# substitution is a command's output, and a redirection of another descriptor or of the output
# feeds nothing.
mkdir -p "$H/fed3na3600"
cp "$IP/post.sh" "$H/fed3na3600/a.sh"
cp "$IP/calm.sh" "$H/fed3na3600/b.sh"
cp "$IP/calm.sh" "$H/fed3na3600/c.sh"
h_pair "a glued fed pattern with no dash in it, where the first match of three posts" "cd fed3na3600 && bash <?.sh" "cd fed3ncalm3600 && bash <?.sh"
h_run "cd fed3na3600 && bash <'?.sh'"
allowed "#3600 a glued pattern in quotes, which the shell hands on as written, is not filled in"
h_run "cd fed3na3600 && bash <<?.sh
echo hi
?.sh"
allowed "#3600 a heredoc whose end word looks like a pattern is not read as a pattern fed with <"
h_run "cd fed3na3600 && bash 3<?.sh"
allowed "#3600 a pattern glued to the redirection of another descriptor is not read as fed on the input"
h_run "cd fed3na3600 && bash >?.sh"
allowed "#3600 a pattern glued to an output redirection is not read as fed on the input"
# A here string and a process substitution were refused as input the gate cannot read, and still
# are, in those words: neither is read as files that post.
h_run "cd fed3na3600 && bash <<<?.sh"
says "#3600 a here string that looks like a pattern stays a check that could not be made" "REFUSED: the gate could not check"
h_run "cd fed3na3600 && bash <(cat ?.sh)"
says "#3600 a process substitution holding a pattern stays a check that could not be made" "REFUSED: the gate could not check"
h_run "cd fed3n3600 && wc -l <?.sh"
allowed "#3600 the glued pattern fed to a program that runs nothing from its input passes"
# source runs the first file a pattern matches and hands it the rest. Every match is read, and a
# later one that posts is refused as a check that could not be made: the first was not seen to
# run what it is handed.
h_run "cd fed2b3600 && source -- -?.sh"
read_refused "#3600 a sourced pattern whose second match posts is refused, every match being read"
says "#3600 and that refusal says the check could not be made" "REFUSED: the gate could not check"
says "#3600 and says what source does with the later matches" "runs the first file the pattern matches and hands it the rest"
h_run "cd fed3n3600 && source ?.sh"
read_refused "#3600 a sourced pattern with no dash in it whose third match posts is refused"
says "#3600 and that refusal says the check could not be made too" "REFUSED: the gate could not check"
h_run "cd fed2a3600 && source -- -?.sh"
says "#3600 a sourced pattern whose first match posts is refused as a post" "REFUSED: this command posts"
h_run "cd fed2calm3600 && source -- -?.sh"
allowed "#3600 a sourced pattern whose matches post nothing passes"

# A refusal claims a post only where the gate saw the command run what posts. python3 runs the file
# PYTHONSTARTUP names only when it is given -i and nothing to run, and imports a warning class's
# module from PYTHONPATH and its own libraries, never from the folder the command runs in (both
# measured): each stays refused, as a check that could not be made.
h_run "PYTHONSTARTUP=startup3600.py python3 -i"
says "#3600 a file PYTHONSTARTUP names before python3 -i, which runs it, is refused as a post" "REFUSED: this command posts"
h_run "PYTHONSTARTUP=startup3600.py python3 quiet.py"
read_refused "#3600 a file PYTHONSTARTUP names before python3 given a script stays refused"
says "#3600 and that refusal says the check could not be made, since python3 runs no startup file there" "could not check"
says "#3600 and says when python3 runs that file" "only where it starts as an interactive session with nothing else to run (given -i, or on a terminal)"
says "#3600 and says what the gate does not check" "does not check whether anything this command starts is a python3 started that way"
# A dash alone in the script's place is python3's input, so nothing to run: `python3 -i -` ran the
# startup file (measured).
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
# An empty entry in PYTHONPATH is the folder the command runs in, and python3 imported the module
# from there (measured), so with one the module beside the command is one PYTHONPATH names.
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
# A module that posts is imported only by a python3 the command starts. In front of a program the
# gate did not see start one the refusal says the check could not be made; where it read a python3
# in what the command runs (a shell's -c string, a script on disk) it claims the post.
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
# Exported, with another program before the python3: the module is read at that program, and the
# refusal claims the post since a python3 is started later on the line.
h_run "export PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud; pytest; python3 quiet.py"
says "#3600 the same exported before another program and then python3 is refused as a post" "REFUSED: this command posts"
h_run "set -a; PYTHONPATH=onpath; PYTHONWARNINGS=error::warnmod.Loud; set +a; python3 quiet.py"
says "#3600 the same set under set -a before python3 is refused as a post" "REFUSED: this command posts"
h_run "python3 quiet.py; export PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud; pip3 --version"
says "#3600 a python3 started before the export is not one that imports the module" "the gate did not see this command start one"
# A command that only mentions a python, as a word some other program is handed, starts none.
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud echo python3"
says "#3600 the same in front of an echo of the word python3 says the gate saw no python3 started" "the gate did not see this command start one"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud git commit -m 'use python3 here'"
says "#3600 the same in front of a commit message that names python3 says the gate saw no python3 started" "the gate did not see this command start one"
# Held in a variable: the gate reads this suite as commands when it is run by name, and takes a
# quoted word that ends in a path to python3 for a python3 the line starts.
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
# The command's own program is a python3 wherever the shell reads one: past a redirection written
# first or among the assignments, and past a runner's option that takes a value.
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
# A variable set in front of one command is that command's alone: a python3 started later on the
# line does not get it, so it is not the python3 that imports the module.
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud pip3 --version; python3 --version"
says "#3600 a module set in front of pip3 alone, with a python3 later on the line, says the gate saw no python3 started" "the gate did not see this command start one"
# What follows a command is read from the last place the command is written: a python3 that ran
# before the variable was exported is not one that gets it.
h_run "git status; python3 quiet.py; export PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud; git status"
read_refused "#3600 a module exported after a python3, in front of a command also written before that python3, stays refused"
says "#3600 and says the gate saw no python3 started" "the gate did not see this command start one"
# python3 given -E or -I ignores both variables, so a module or a startup file that posts is not
# one the gate saw it load: refused still, as a check that could not be made.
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
# The word after a bare -W or -X is that option's value, whatever it looks like: python3 -W -E
# prints "Invalid -W option ignored" and reads the variables (measured 2026-12-02, Python 3.14.4:
# sys.flags.ignore_environment 0, and isolated 0 for -X -I).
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
# A python3 is named by a word of its own: the letters inside another word are that word's.
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud make micropython"
says "#3600 the same in front of a command that names micropython says the gate saw no python3 started" "the gate did not see this command start one"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud make pythonic"
says "#3600 the same in front of a command that names pythonic says the gate saw no python3 started" "the gate did not see this command start one"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud make python-build"
says "#3600 the same in front of a command that names python-build says the gate saw no python3 started" "the gate did not see this command start one"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::warnmod.Loud ls my-python docs.python"
says "#3600 the same in front of words that end in python says the gate saw no python3 started" "the gate did not see this command start one"
# The session's own PYTHONPATH is the one a command that sets none runs with, and an empty entry in
# it names the folder the command runs in as one in the command's own value does.
PYTHONPATH="$H/onpath:" h_run "PYTHONWARNINGS=error::herewarn.Loud python3 quiet.py"
says "#3600 a PYTHONWARNINGS module beside the command, with an empty entry in the session's own PYTHONPATH, is refused as a post" "REFUSED: this command posts"
PYTHONPATH="$H/onpath" h_run "PYTHONWARNINGS=error::herewarn.Loud python3 quiet.py"
says "#3600 the same with no empty entry in the session's own PYTHONPATH says the check could not be made" "REFUSED: the gate could not check"
PYTHONPATH="$H/onpath:" h_run "PYTHONWARNINGS=error::herecalm.Loud python3 quiet.py"
allowed "#3600 the same empty entry where the module beside the command posts nothing passes"
# A module the gate finds and cannot follow (its own import is found nowhere) is refused as unread
# where the command runs python3, and left alone in front of any other program: which Python, if
# any, that program starts is not the gate's to tell, and the wrapper starts the gate for every
# command that sets PYTHONWARNINGS.
printf '%s\n' 'import nosuchmodule3600' 'class Loud(Warning): pass' > "$H/onpath/gonewarn3600.py"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::gonewarn3600.Loud pip3 --version"
allowed "#3600 a PYTHONWARNINGS module the gate cannot follow, in front of a program that is not python3, passes"
h_run "PYTHONPATH=onpath PYTHONWARNINGS=error::gonewarn3600.Loud python3 quiet.py"
read_refused "#3600 the same module in front of python3 is refused as unread"
says "#3600 and that refusal says the gate could not check it" "REFUSED: the gate could not check"
# PYTHONPATH added to with += in front of python3 is read, so a -W module in the folder it adds is
# found: refused where the module posts, and passing where it posts nothing.
h_pair "a -W module found through a PYTHONPATH the command adds to with +=" "PYTHONPATH+=:onpath python3 -W error::warnmod.Loud quiet.py" "PYTHONPATH+=:onpath python3 -W error::calmwarn.Loud quiet.py"
h_run "PYTHONPATH+=:onpath python3 -W error::warnmod.Loud quiet.py"
says "#3600 and that refusal claims the post" "REFUSED: this command posts"
# NAME+=value in front of a command adds to the value the line gave the variable before it: after
# `export PYTHONPATH=on`, `PYTHONPATH+=path` hands the program onpath. A PYTHONWARNINGS module is
# looked for through that value too, one more reading beside the one there was (the session's
# value with the += added), and a module either finds to post refuses.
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
# The command's own PYTHONPATH= word is the value a += after it adds to, with no statement before
# the command giving the variable anything.
h_pair "a PYTHONWARNINGS module found through a PYTHONPATH the command sets and then adds to with +=, in front of pip3" "PYTHONPATH=on PYTHONPATH+=path PYTHONWARNINGS=error::warnmod.Loud pip3 --version" "PYTHONPATH=on PYTHONPATH+=path PYTHONWARNINGS=error::calmwarn.Loud pip3 --version"
h_run "PYTHONPATH=on PYTHONPATH+=path PYTHONWARNINGS=error::warnmod.Loud python3 quiet.py"
says "#3600 the same in front of python3 is refused as a post" "REFUSED: this command posts"
# The reading there was is kept, so the quiet commands it refuses, for a module it does not find,
# stay refused: nothing this reading adds lets a command through.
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
# The note on a dash named file says where the word stood: a package a launcher runs is handed
# every word after it, and none of them followed --, a lone dash or a script.
mkdir -p "$H/optfx3600"
cp "$IP/post.sh" "$H/optfx3600/--flag"
h_run "cd optfx3600 && npx prettier --flag ."
read_refused "#3600 a package runner handed a word that names a posting file with a leading dash is refused"
says "#3600 and the note says the word is an argument the package is handed" "is an argument it is handed"
h_run "bash -- -sends3600.sh"
says "#3600 and the note on a script after -- still says where that word stood" "after --, a lone - or its script"

echo

echo "passed: $pass, failed: $fail"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"

[ "$fail" -eq 0 ]
