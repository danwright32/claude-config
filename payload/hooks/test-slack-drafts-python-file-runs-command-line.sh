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

echo "slack drafts only: a call that runs the file at a path, handed an archive or a folder whose __main__ is not text, is refused as unread (claude-config#3441)"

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
p_code() { run_at "python3 -c \"$1\"" "$P"; }
unread_3441() {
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
  p_code "import runpy; runpy.run_path('pkg')"
  read_refused "#3441 runpy.run_path of a folder whose __main__.py posts is refused, as before"
  run_at "bash wraps.sh" "$P"
  allowed "#3441 the same call in a script on disk is left as it was"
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
run_failing_3441() {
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

mkdir -p "$P/qpycdir"
printf '%s\n' 'import runpy, sys' 'runpy.run_path(sys.argv[1])' > "$P/runner.py"
printf '%s\n' 'import sys' 'print(len(sys.argv[1]))' > "$P/reader.py"
printf '%s\n' 'python3 pkg' > "$P/runs-pkg.sh"
printf '%s\n' 'python3 qpkg' > "$P/runs-qpkg.sh"
printf '%s\n' 'python3 quiet.zip' > "$P/runs-zip.sh"
ln -s pkg "$P/link"
ln -s qpkg "$P/qlink"
p_run() { run_at "$1" "${2:-$P}"; }
p_pair() {
  p_run "${1//DIR/$2}"
  read_refused "#3441 a folder whose __main__.py posts is refused: ${1//DIR/$2}"
  says "#3441 and the refusal names the file python3 runs: ${1//DIR/$2}" "__main__.py"
  p_run "${1//DIR/$3}"
  allowed "#3441 and its twin whose __main__.py posts nothing passes: ${1//DIR/$3}"
}

p_run "python3 pkg/__main__.py"
read_refused "#3441 the control: python3 run on the folder's __main__.py by its path is refused"
p_run "python3 qpkg/__main__.py"
allowed "#3441 the control: and on the quiet folder's passes"

p_pair "python3 DIR" pkg qpkg
p_pair "python3 ./DIR/" pkg qpkg
p_pair "python3 $P/DIR" pkg qpkg
p_pair "python3 DIR one two" pkg qpkg
p_pair "python3 DIR" link qlink

p_pair "python3 -I DIR" pkg qpkg
p_pair "python3 -B DIR" pkg qpkg
p_pair "python3 -X dev DIR" pkg qpkg
p_pair "python3 -u -W ignore DIR" pkg qpkg
p_pair "python3 -- DIR" pkg qpkg
p_pair "python DIR" pkg qpkg
p_pair "python3.12 DIR" pkg qpkg
p_pair "/usr/bin/python3 DIR" pkg qpkg
p_pair "env python3 DIR" pkg qpkg
p_pair "nohup python3 DIR" pkg qpkg
p_pair "pypy3 DIR" pkg qpkg

p_pair "D=DIR; python3 \"\$D\"" pkg qpkg
p_pair "cd DIR && python3 ." pkg qpkg
p_pair "cd sub && python3 ../DIR" pkg qpkg
p_pair "bash -c 'python3 DIR'" pkg qpkg
p_pair "bash runs-DIR.sh" pkg qpkg

p_pair "python3 DIR*" pk qpk
p_run "python3 {pkg,qpkg}"
read_refused "#3441 a brace pattern naming the folder whose __main__.py posts is refused"
p_run "python3 {qpkg,nomain}"
allowed "#3441 and one naming only folders that post nothing passes"
p_run "python3 'pk*'"
allowed "#3441 a quoted pattern is python3's own text, which names no folder, and passes"

p_run "mkdir made && cp posts.py made/__main__.py && python3 made"
read_refused "#3441 a folder the same command makes around a file that posts is refused"
p_run "mkdir made && cp quiet.py made/__main__.py && python3 made"
allowed "#3441 and one it makes around a quiet file passes"
p_run "cp -r pkg copied && python3 copied"
read_refused "#3441 a folder the same command copies from one whose __main__.py posts is refused"
p_run "cp -r qpkg copied && python3 copied"
allowed "#3441 and a copy of the quiet one passes"

p_run "python3 -c \"import os; os.system('python3 pkg')\""
read_refused "#3441 inline code whose command line starts python3 on the folder is refused"
p_run "python3 -c \"import os; os.system('python3 qpkg')\""
allowed "#3441 and on the quiet folder passes"

p_run "python3 runner.py posts.py"
read_refused "#3441 the control: a script that runs what it is handed, handed a file that posts, is refused"
p_run "python3 runner.py pkg"
read_refused "#3441 the same script handed a folder whose __main__.py posts is refused"
p_run "python3 runner.py qpkg"
allowed "#3441 and handed the quiet folder passes"
p_run "python3 reader.py pkg"
allowed "#3441 a script that only reads its arguments, handed the folder, passes"

echo "slack drafts only: a folder python3 runs nothing from, or one that posts nothing, passes (claude-config#3441)"

p_run "python3 nomain"
allowed "#3441 a folder holding no __main__.py runs nothing and passes"
p_run "python3 quiet.py"
allowed "#3441 a plain script that posts nothing passes"
p_run "python3 quiet.py nomain"
allowed "#3441 a plain script handed a folder with no __main__.py passes"
p_run "ls pkg"
allowed "#3441 a program that only lists the folder passes"
p_run "python3 -m py_compile pkg/__main__.py"
allowed "#3441 compiling the folder's file runs none of it and passes, as before"

echo "slack drafts only: python3 handed an archive, or a folder whose __main__ is not text, is refused as unread (claude-config#3441)"

( cd "$P/qpkg" && python3 -m zipfile -c ../quiet.zip __main__.py ) \
  && ( cd "$P" && python3 -c 'import py_compile; py_compile.compile("quiet.py", cfile="qpycdir/__main__.pyc")' )
cp "$P/app.zip" "$P/named.py" 2>/dev/null
cp "$P/app.zip" "$P/noext" 2>/dev/null
p_unread() {
  p_run "$2"
  read_refused "#3441 $1 is refused: $2"
  says "#3441 and the refusal says the gate could not check it: $2" "could not check"
}
if [ -s "$P/app.zip" ] && [ -s "$P/quiet.zip" ] && [ -s "$P/deep.zip" ] && [ -s "$P/qdeep.zip" ] && [ -s "$P/quiet.pyz" ] \
    && [ -s "$P/pycdir/__main__.pyc" ] && [ -s "$P/qpycdir/__main__.pyc" ] && [ -s "$P/front.py" ]; then
  p_unread "python3 handed an archive whose __main__.py posts" "python3 app.zip"
  p_unread "python3 handed an archive is refused whatever it holds, so one that posts nothing" "python3 quiet.zip"
  p_unread "an archive by its full path" "python3 $P/quiet.zip"
  p_unread "an archive behind options" "python3 -I -X dev quiet.zip"
  p_unread "an archive a pattern names" "python3 quiet.z*"
  p_unread "an archive with a #! line in front" "python3 quiet.pyz"
  p_unread "an archive with a Python file's text in front" "python3 front.py"
  p_unread "an archive under a name that says Python" "python3 named.py"
  p_unread "an archive under a name that says nothing" "python3 noext"
  p_unread "a path under an archive, whose __main__.py posts" "python3 deep.zip/inner"
  p_unread "a path under an archive that posts nothing" "python3 qdeep.zip/inner"
  p_unread "a folder whose only __main__ is compiled, from a file that posts" "python3 pycdir"
  p_unread "a folder whose only __main__ is compiled, from a quiet file" "python3 qpycdir"
  p_unread "a folder holding a package named __main__ beside a quiet __main__.py" "python3 mpkg"
  p_unread "inline code that starts python3 on an archive" "python3 -c \"import subprocess; subprocess.run(['python3', 'app.zip'])\""
  p_unread "an archive the same command copies and runs" "cp quiet.zip run.zip && python3 run.zip"
  p_run "bash runs-zip.sh"
  allowed "#3441 a script on disk that starts python3 on an archive is left as it was"
  p_run "python3 quiet.py quiet.zip"
  allowed "#3441 a plain script handed an archive as an argument passes"
  p_run "python3 -c \"import sys; print(len(open(sys.argv[1], 'rb').read()))\" quiet.zip"
  allowed "#3441 code that only reads an archive it is handed passes"
  p_run "python3 -m zipfile -l quiet.zip"
  allowed "#3441 listing an archive with the standard library's own tool passes"
  p_run "unzip -l quiet.zip"
  allowed "#3441 another program handed the archive passes"
  mkdir -p "$P/later/turns"
  cp "$P/quiet.py" "$P/later/turns/__main__.py"
  p_run "python3 turns" "$P/later"
  allowed "#3441 a folder whose __main__.py posts nothing passes"
  cp "$P/posts.py" "$P/later/turns/__main__.py"
  p_run "python3 turns" "$P/later"
  read_refused "#3441 and once its __main__.py posts the same command is refused, not served from the cache"
  p_run "python3 arrives" "$P/later"
  allowed "#3441 a word naming no folder yet passes"
  mkdir -p "$P/later/arrives"
  cp "$P/posts.py" "$P/later/arrives/__main__.py"
  p_run "python3 arrives" "$P/later"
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

o_run() { run_at "$1" "${2:-$O}"; }
o_pair() {
  o_run "$2"
  read_refused "#3539 $1 is refused"
  o_run "$3"
  allowed "#3539 $1, where nothing it runs posts, passes"
}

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

o_pair "the script and -m in a shell's -c string" "bash -c 'python3 posts.py -m x'" "bash -c 'python3 quiet.py -m x'"
o_pair "the script and -m in a shell script on disk" "bash run.sh" "bash runcalm.sh"
o_pair "the script and -m started by inline code" "python3 -c \"import os; os.system('python3 posts.py -m x')\"" "python3 -c \"import os; os.system('python3 quiet.py -m x')\""
o_pair "the script and -m behind env" "env python3 posts.py -m x" "env python3 quiet.py -m x"
o_pair "the script and -m through a variable" "S=posts.py; python3 \"\$S\" -m x" "S=quiet.py; python3 \"\$S\" -m x"

o_pair "node handed a script with -m after it" "node post.js -m x" "node calm.js -m x"
o_pair "ruby handed a script with -m after it" "ruby post.rb -m x" "ruby calm.rb -m x"
o_pair "perl handed a script with -m after it" "perl post.pl -m x" "perl calm.pl -m x"

o_run "python3 -- -m quietmod" "$O/dashm"
read_refused "#3539 a script named -m after -- is refused"
o_run "python3 -- -quiet.py quietmod" "$O/dashm"
allowed "#3539 a script named -m after --, where nothing it runs posts, passes"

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

o_pair "code glued to -c" "python3 -c'import posts'" "python3 -c'import quiet'"
o_pair "code glued to -c in double quotes" "python3 -c\"import posts\"" "python3 -c\"import quiet\""
o_pair "code glued to -c after other letters" "python3 -Bc'import posts'" "python3 -Bc'import quiet'"
o_pair "code glued to -c that runs a file it names, a quiet file after it" "python3 -c'import runpy; runpy.run_path(\"posts.py\")' quiet.py" "python3 -c'import runpy; runpy.run_path(\"quiet.py\")' quiet.py"
o_pair "code given by -c after five other letters" "python3 -bBEsuc 'import posts'" "python3 -bBEsuc 'import quiet'"
o_pair "code glued to -c that runs the file it is handed" "python3 -c'import runpy, sys; runpy.run_path(sys.argv[1])' posts.py" "python3 -c'import runpy, sys; runpy.run_path(sys.argv[1])' quiet.py"
o_run "python3 -c'print(1)' posts.py"
refused "#3539 quiet code glued to -c, handed a file that posts, is still refused as it was (the earlier reading is kept)"

o_pair "a script after -Wc, which is -W with the value c" "python3 -Wc posts.py" "python3 -Wc quiet.py"
o_pair "a script after -Xc" "python3 -Xc posts.py" "python3 -Xc quiet.py"
o_pair "a script after -BWc" "python3 -BWc posts.py" "python3 -BWc quiet.py"
o_pair "a script after -BW and its value, a quiet file" "python3 -BW quiet.py posts.py" "python3 -BW ignore quiet.py"
o_pair "a script after -BX and its value, a quiet file" "python3 -BX quiet.py posts.py" "python3 -BX ignore quiet.py"
o_pair "a module after -BW and its value" "python3 -BW ignore -m doc" "python3 -BW ignore -m tic"

o_pair "a module glued to -m whose name ends in c" "python3 -mdoc" "python3 -mtic"
o_pair "that module with a file after it" "python3 -mdoc quiet.py" "python3 -mtic quiet.py"

o_pair "a -W value naming a class in a module that posts" "PYTHONPATH=onpath python3 -W error::warnmod.Loud quiet.py" "PYTHONPATH=onpath python3 -W error::calmwarn.Loud quiet.py"
o_pair "that -W value glued to -W" "PYTHONPATH=onpath python3 -Werror::warnmod.Loud quiet.py" "PYTHONPATH=onpath python3 -Werror::calmwarn.Loud quiet.py"
o_pair "that -W value before code given by -c" "PYTHONPATH=onpath python3 -W error::warnmod.Loud -c 'print(1)'" "PYTHONPATH=onpath python3 -W error::calmwarn.Loud -c 'print(1)'"
o_run "python3 -W error::DeprecationWarning quiet.py"
allowed "#3539 a -W value naming a built in warning passes"
o_run "python3 -W ignore::nosuchmodule3539.Loud quiet.py"
allowed "#3539 a -W value naming a class in a module found nowhere passes"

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

o_run "python3 '-Wc' \"\$X\""
read_refused "#3539 an option word in quotes before a path the shell fills in is refused as unread"
says "#3539 and that refusal says the gate could not check it" "could not check"
printf '%s\n' "python3 '-Wc' \"\$X\"" > "$O/unread.sh"
o_run "bash unread.sh"
allowed "#3539 the same words in a script on disk are left as they were"

o_run "python3 -m quietmod posts.py"
allowed "#3539 a module that runs nothing, handed a file that posts, passes as before"
o_run "python3 -c 'print(1)' -m posts.py"
allowed "#3539 code that runs nothing, with -m and a file that posts after it, passes as before"
o_run "python3 quiet.py -c 'import posts'"
allowed "#3539 a script that runs nothing, with -c and code after it, passes as before"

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
run_failing_3539() {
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

echo
sdg_harness_result
