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

mkdir -p "$IP/sub" "$IP/pkg" "$IP/qpkg" "$IP/later"
cp "$IP/posts.py" "$IP/sub/deep.py"
cp "$IP/quiet.py" "$IP/sub/calm.py"
cp "$IP/posts.py" "$IP/pkg/__main__.py"
cp "$IP/quiet.py" "$IP/qpkg/__main__.py"
cp "$IP/posts.py" "$IP/noext"
cp "$IP/quiet.py" "$IP/qnoext"
printf '%s\n' 'bash post.sh' > "$IP/shrun"
printf '%s\n' 'bash calm.sh' > "$IP/shcalm"
printf '%s\n' '__import__("urllib.request").request.urlopen("https://slack.com/api/chat.postMessage", data=b"x")' > "$IP/expr.txt"
printf '%s\n' '1 + 1' > "$IP/sum.txt"
printf '%s\n' '{"a": 1}' > "$IP/data.json"
printf '%s\n' '{"url": "https://slack.com/api/chat.postMessage"}' > "$IP/named.json"
ip_code() { run_at "python3 -c \"$1\"" "${2:-$IP}"; }
ip_pair() {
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

ip_mod() {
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

ip_code "import subprocess, json; print(json.load(open('./named.json')))"
read_refused "#3397 code that can run code, naming a data file that names an endpoint, is refused"
ip_code "import subprocess; print(open('./posts.py').read())"
read_refused "#3397 code that can run code, printing a file that posts, is refused: the two cannot be told apart"

ip_code "import shutil; shutil.copy('posts.py', 'copy.py')"
read_refused "#3397 code importing a module not known to be unable to run code, copying a file that posts, is refused"
ip_code "import shutil; shutil.copy('quiet.py', 'copy.py')"
allowed "#3397 and copying the quiet twin passes"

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

printf '%s\n' "python3 -c \"import runpy; runpy.run_path('./posts.py')\"" > "$IP/wrap.sh"
printf '%s\n' "python3 -c \"import runpy; runpy.run_path('./quiet.py')\"" > "$IP/wrapq.sh"
printf '%s\n' "python3 -c \"import runpy; runpy.run_path(input())\"" > "$IP/wrapu.sh"
run_at "bash wrap.sh" "$IP"
read_refused "#3397 a script on disk whose inline Python runs a file that posts is refused"
run_at "bash wrapq.sh" "$IP"
allowed "#3397 and one whose inline Python runs the quiet twin passes"
run_at "bash wrapu.sh" "$IP"
allowed "#3397 and one whose inline Python runs a path that cannot be worked out is left as it was"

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

ip_code "print 'x'; exec(open(raw_input()).read())"
read_refused "#3397 code the gate cannot parse, running a file by a path it builds, is refused"
says "#3397 and the refusal says it cannot be parsed" "cannot parse"
ip_code "print 'x'; exec(open('./posts.py').read())"
read_refused "#3397 code the gate cannot parse, running a file that posts by a path written out, is refused"
says "#3397 and that refusal names the file" "posts.py"
ip_code "print 'x'; y = 1"
allowed "#3397 code the gate cannot parse that names no way to run a file passes as before"

ip_code "print 'x'; y = 'exec'"
read_refused "#3397 code the gate cannot parse that only holds the word exec in a string is refused: the two cannot be told apart"
printf '%s\n' "python3 -c \"print 'x'; exec(open(raw_input()).read())\"" > "$IP/wrapp.sh"
run_at "bash wrapp.sh" "$IP"
allowed "#3397 and the same code in a script on disk is left as it was"

echo "slack drafts only: an error inside the reading refuses the call, never lets it through (claude-config#3397)"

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
run_failing() {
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

echo
sdg_harness_result
