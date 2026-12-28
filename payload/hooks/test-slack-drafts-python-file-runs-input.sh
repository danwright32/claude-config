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

echo "slack drafts only: input run after -i given to python3 or node, or after -d given to perl (claude-config#3600)"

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

h_run "python3 quiet.py -i < posts.py"
allowed "#3600 the word -i after the script is the script's own argument, and passes as before"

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

h_run "f() { python3 -i quiet.py; }; f"
read_refused "#3600 a function whose body runs a script given -i, called with nothing fed, is refused"
says "#3600 and that refusal says the gate could not check it" "could not check"
h_run "f() { python3 -i quiet.py; }; f < posts.py"
read_refused "#3600 the same function whose call is fed a file that posts is refused"
says "#3600 and that refusal claims the post" "REFUSED: this command posts"
h_run "f() { python3 -i quiet.py; }; f < quiet.py"
read_refused "#3600 the same function whose call is fed a quiet file is refused"
says "#3600 and that refusal says the gate could not check it, as the call alone" "could not check"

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

h_run "python3 -i quiet.py 0\\
>&3 # https://slack.com/api/chat.postMessage"
read_refused "#3600 0>& written with a backslash and a line break inside it is refused"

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

echo
sdg_harness_result
