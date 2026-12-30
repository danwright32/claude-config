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

echo "slack drafts only: a script named with a leading dash, and a pattern the shell fills in (claude-config#3600)"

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

h_run "bash -x calm3600.sh"
allowed "#3600 an option before the script is not read as the file of the same name"
h_run "bash calm3600.sh -x"
allowed "#3600 a file named with a dash, handed to a script that runs nothing, passes"
h_run "bash runs3600.sh -x"
read_refused "#3600 the same file handed to a script that runs what it is handed is refused"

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

h_run "cd g3600/sub3600 && bash -- -g*.sh" "$T"
read_refused "#3600 a dash named pattern after a cd, from a folder with no dash named file, is refused"
h_run "cd g3600/subcalm3600 && bash -- -g*.sh" "$T"
allowed "#3600 a dash named pattern after a cd, where nothing it runs posts, passes"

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

h_run "python3<?.py" "$H/fedpy3600"
read_refused "#3600 a pattern glued to the < straight after python3, a name that ends in a digit, is refused"
h_run "python3<?.py" "$H/fedpycalm3600"
allowed "#3600 the same pattern, where nothing it runs posts, passes"
h_pair "a pattern glued to the < straight after a word of bash -s that ends in a digit" "cd fed3n3600 && bash -s -- a2<?.sh" "cd fed3ncalm3600 && bash -s -- a2<?.sh"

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

h_run "cd fed3na3600 && bash <<<?.sh"
says "#3600 a here string that looks like a pattern stays a check that could not be made" "REFUSED: the gate could not check"
h_run "cd fed3na3600 && bash <(cat ?.sh)"
says "#3600 a process substitution holding a pattern stays a check that could not be made" "REFUSED: the gate could not check"
h_run "cd fed3n3600 && wc -l <?.sh"
allowed "#3600 the glued pattern fed to a program that runs nothing from its input passes"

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

mkdir -p "$H/optfx3600"
cp "$IP/post.sh" "$H/optfx3600/--flag"
h_run "cd optfx3600 && npx prettier --flag ."
read_refused "#3600 a package runner handed a word that names a posting file with a leading dash is refused"
says "#3600 and the note says the word is an argument the package is handed" "is an argument it is handed"
h_run "bash -- -sends3600.sh"
says "#3600 and the note on a script after -- still says where that word stood" "after --, a lone - or its script"

echo
sdg_harness_result
