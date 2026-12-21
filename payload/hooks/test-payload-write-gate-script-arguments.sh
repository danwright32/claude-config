#!/usr/bin/env bash
# Tests for the payload write gate reading a write a script file makes to a path it is handed as
# an argument (claude-config#5400).
#
# A shell script file whose text sends its output to "$1" names no place: the place is a word of
# the command that runs it, so the gate reads the file and the command together. Where a script
# file the gate can read writes to an argument, that argument as the call passes it is judged as
# a write.
#
# What this suite holds:
#   1. the run on record: the script written and run in one call, and the same script on disk;
#   2. the other ways a script names what it is handed: every argument, a shifted one, a name
#      that copies one, a place under or beside one, an option's value;
#   3. a program of the script that writes the argument it is given;
#   4. an argument handed to what the gate cannot read (eval, a shell string, a program file,
#      the arguments run as a command), let through as the same typed in the call is, and a
#      script file that cannot be read at all, which stays refused;
#   5. a script file that hands its argument on to a script file;
#   6. twins that stay let through: a script that only reads what it is handed, a write to an
#      argument outside payload, a function writing its own argument, a name no argument set,
#      a redirection that only reads, an argument inside the name of a file under a folder of
#      the script;
#   7. only the argument a write names is judged, and every one where that cannot be told
#      (after a shift, in a loop over them all); a file a shell reads and runs is read;
#   8. drafts of the gate, each one line different, which these rows catch;
#   9. words the call hands that may be no word or several when it runs, so that which word is
#      which argument cannot be told: each word that may be the one written is judged;
#  10. a reading of the arguments that fails, in drafts of the gate made to fail at one step: the
#      call is refused in the words of what could not be read, never let through, where the
#      payload file is named by the call, only by a script file, or by two names of a script
#      file between them; a failure anywhere else in the reading of script files is refused the
#      same way by the handler of that reading; and a step that cannot tell takes the reading
#      that judges more;
#  11. more ways a script comes to write what it is handed: in a name the call sets and hands
#      on, through a name the script fills by read, mapfile, printf -v, an item of a list or
#      ${NAME:=word}, behind the folder it stands in written as a word of its own, through a
#      function it calls with the argument, and from a file it sources with no words; each
#      with twins that stay let through and drafts of the gate;
#  12. functions that call one another more deeply than the rounds that settle them, where what
#      the file does at its top is still judged and a file that only reads is still let through;
#      and forms beside those of section 11: a function on one line with a bare for, a file
#      sourced with a redirection or inside a called function, a name of the call behind a
#      default, the value printf -v gives a name, and an argument outside quotes handed to a
#      function.
#
# Every file here is a stand in under a temporary folder. The watcher is a real process with a
# real command line, for the reason test-payload-write-gate.sh gives.
set -uo pipefail


. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/payload-write-gate.sh"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
not_run(){ # not_run <why>
  echo "test-payload-write-gate-script-arguments: $1" >&2
  printf 'SUITE-NOT-RUN %s\n' "$1"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
}
[ -f "$HOOK" ] || not_run "needs payload-write-gate.sh beside it"

# A failed mktemp must stop the suite: an empty FIX would make the EXIT trap remove the folder it ran in.
FIX_MADE="$(mktemp -d "${TMPDIR:-/tmp}/payload-write-gate-arguments.XXXXXXXX")" || not_run "mktemp -d made no folder to work in"
FIX="$(cd "$FIX_MADE" && pwd -P)" || not_run "cannot enter $FIX_MADE"
[ -n "$FIX" ] && [ -d "$FIX" ] || not_run "the work folder $FIX_MADE resolved to nothing"
trap 'rm -rf "$FIX"; [ -n "${WPID:-}" ] && kill "$WPID" 2>/dev/null; true' EXIT

# The development checkout, the clone the daemon runs from, a notes folder N where the script
# files are, and a scratch folder E.
D="$FIX/dev"; N="$FIX/notes"; E="$FIX/elsewhere"
mkdir -p "$D/payload/hooks" "$D/tests" "$FIX/src/payload/hooks" "$E" "$N" "$FIX/state"
: > "$D/claude-sync"
: > "$FIX/src/claude-sync"
: > "$D/payload/LESSONS.md"
: > "$D/payload/hooks/x.sh"
: > "$D/tests/a.sh"
: > "$E/a"
git init -q "$D" 2>/dev/null
git init -q "$FIX/src" 2>/dev/null
[ -e "$D/.git" ] && [ -e "$FIX/src/.git" ] || not_run "the fixture checkouts could not be made git checkouts"
P="$D/payload/hooks/x.sh"

# script <name> <line>...: a script file in the notes folder, one line for each word given.
script(){ local name="$1"; shift; printf '%s\n' "$@" > "$N/$name"; }

# The script on record, and the same run by its own name.
script w.sh 'echo x > "$1"'
script w-run '#!/bin/bash' 'echo x > "$1"'
chmod +x "$N/w-run"
# Every argument, written out in the ways a script names them.
script all.sh 'for f in "$@"; do echo x > "$f"; done'
script each.sh 'for f; do echo x > "$f"; done'
script star.sh 'for f in $*; do echo x > $f; done'
script braced.sh 'echo x >> "${1}"'
script default.sh "echo x > \"\${2:-$E/none}\""
script last.sh 'echo x > "${!#}"'
script shift.sh 'shift' 'echo x > "$1"'
script named.sh 'f=$1; echo x > "$f"'
script named-twice.sh 'a="$1"' 'b="$a"' 'echo x > "$b"'
script export.sh 'export OUT="$1"' 'echo x > "$OUT"'
script under.sh 'echo x > "$1/y.sh"'
script beside.sh 'echo x > "$(dirname "$1")/y.sh"'
script option.sh 'while getopts "o:" k; do case "$k" in o) out="$OPTARG" ;; esac; done' 'echo x > "$out"'
script list.sh 'all=("$@")' 'echo x > "${all[0]}"'
script second.sh 'cat "$1" > "$2"'
script in-function.sh 'out=$1' 'put() { echo x > "$out"; }' 'put'
script group.sh '{ echo a; echo b; } > "$1"'
# A program of the script that writes the argument it is given.
script tee.sh 'echo x | tee "$1" > /dev/null'
script cp.sh 'cp /dev/null "$1"'
script rm.sh 'rm -f "$1"'
script sed.sh 'sed -i "" "s/a/b/" "$1"'
script touch.sh 'touch "$1"'
script mv.sh "mv $E/a \"\$1\""
# An argument whose use cannot be read.
script eval.sh 'eval "echo x > $1"'
script string.sh "bash -c 'echo x > \"\$0\"' \"\$1\""
script program.sh "python3 $N/any.py \"\$1\""
printf '%s\n' 'import sys' 'open(sys.argv[1], "w").write("x")' > "$N/any.py"
script runs.sh '"$@"'
# A script file that hands its argument on to a script file, and one that names the place itself.
script outer.sh "bash $N/w.sh \"\$1\""
script outer-twice.sh "bash $N/outer.sh \"\$1\""
script outer-says.sh "bash $N/w.sh $P"
script outer-reads.sh "bash $N/r.sh \"\$1\""
# Scripts that only read what they are handed.
script r.sh 'cat "$1"'
script reads.sh '[ -f "$1" ] && wc -l < "$1"' 'grep -c x "$1" || true' 'head -3 "$1" > /dev/null' \
  'n=$(wc -l < "$1")' 'echo "$n lines in $1, of $# given"' 'sed -n 1,3p "$1"' "diff \"\$1\" \"\$2\" > $E/d.txt || true"
script function.sh 'put() { echo x > "$1"; }' "put $E/out.txt" 'cat "$1"'
script function-two.sh 'function put {' '  { echo a; echo b; } > "$1"' '}' "put $E/out.txt" 'cat "$1"'
script function-three.sh 'put(){ # put <file>' '  echo a > "$1"' '}' 'take()' '{' '  cp /dev/null "$1"' '}' \
  "put $E/out.txt; take $E/out2.txt" 'cat "$1"'
script awk.sh "awk '{ print \$1 }' \"\$1\" > $E/col.txt"
script own-name.sh "out=$E/o.txt" 'echo "$1" > "$out"'
script count.sh 'n=$#' "echo x > \"$E/n\$n.txt\""
script filter.sh 'sed s/a/b/ "$1" > "$2"'
script copy.sh 'cp "$1" "$2"'
script named-second.sh 'in="$1"; out="$2"' 'wc -l < "$in" > "$out"'
script sources.sh '. "$1" || exit 1' 'echo done'
# The argument read through an input redirection whose words only the run can work out.
script here-string.sh 'read -r first rest <<< "$(head -n 1 "$1")"' 'echo "$first"'
script from-process.sh 'while read -r line; do echo "$line"; done < <(grep x "$1")'
# A name set in a command that holds the argument, from a value that does not.
script set-beside.sh "STORE=$E" 'text="$(STORE="$STORE" cat "$1")"' 'echo "$text" > "$STORE/out.txt"'
# The argument inside the name of a file, under a folder the script names itself: the write lands
# under that folder, and a target of a script that starts with a value the gate cannot work out
# is left by the reading of its redirections too.
script under-own.sh "work=$E" 'name="$(basename "$1")"' 'echo x > "$work/seen-$name.txt"'
script copy-under.sh "copy=$E/copy" 'for f in "$@"; do t="$copy/$f"; echo x > "$t"; done'
script under-literal.sh "echo x > $E/\$1"
# The argument at the head of the word behind what leaves it where it is.
script dot-slash.sh 'echo x > "./$1"'
script from-here.sh 'echo x > "$PWD/$1"'
script runs-file.sh 'bash "$1"'
script runs-first.sh '"$1" < /dev/null'
# Scripts that write one argument and read another, and one that writes its third.
script swap.sh 'sed s/a/b/ "$2" > "$1"'
script third.sh 'echo x > "$3"'
# Script files that hand on words the call does not hold.
script outer-none.sh "bash $N/w.sh \"\$@\" $P"
script outer-value.sh "T=$P" "bash $N/w.sh \"\$T\""
# The payload file joined from two names, neither of which holds the word payload.
script outer-joined.sh "A=$D/pay" "B=load/hooks/x.sh" "bash $N/w.sh \"\$A\$B\""
# A quote the shell closes past a backslash, in front of the argument, with and without a
# quoted word behind it.
script ansi.sh "rm -f \$'it\\'s' \"\$1\" 'a b'"
script ansi-last.sh "rm -f \$'it\\'s' \"\$1\""
# A function, then a group whose output goes to the argument.
script fn-group.sh 'f() {' '  echo a' '}' '{ echo x; } > "$1"'
script prefixed.sh 'LC_ALL=C rm -f "$1" 2> /dev/null'

HOLD="$FIX/hold"
PIDF="$FIX/watch.pid"
# It sleeps longer than this suite is allowed to run, and the last check says so if it ever goes.
( bash -c 'exec -a "'"$FIX"'/src/claude-sync watch" sleep 1500' </dev/null >/dev/null 2>&1 &
  printf '%s\n' "$!" > "$PIDF" ) </dev/null >/dev/null 2>&1
WPID="$(cat "$PIDF" 2>/dev/null)"
for _ in $(seq 1 200); do
  case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in *claude-sync*watch*) break ;; esac
done
case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) ;;
  *) not_run "the fixture watcher process could not be started with a readable command line" ;;
esac

RC=0; OUT=""
unset CLAUDE_CODE_SESSION_ID
SID="11111111-aaaa-4bbb-8ccc-000000000002"
runbash(){ # runbash <command> [cwd, the development checkout when left out]
  OUT="$(python3 -c '
import json, sys
print(json.dumps({"tool_name": "Bash", "session_id": sys.argv[3], "cwd": sys.argv[2], "tool_input": {"command": sys.argv[1]}}))
' "$1" "${2:-$D}" "$SID" | env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PAYLOAD_WRITE_STATE_DIR="$FIX/state" bash "${GATE:-$HOOK}" 2>&1)"; RC=$?
}
refused(){ if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, said: ${OUT:0:160}"; fi; }
allowed(){
  if [ "$RC" -eq 0 ] && [ -z "$(printf '%s' "$OUT" | tr -d '[:space:]')" ]; then check "$1" ok
  else check "$1" "exit $RC, said: ${OUT:0:160}"; fi
}
says(){ case "$OUT" in *"$2"*) check "$1" ok ;; *) check "$1" "did not say '$2', said: ${OUT:0:160}"; esac; }
# The refusal a write typed out gets: by the checkout's payload folder, in the words of a write,
# from the reading of script files.
as_a_write(){ # as_a_write <row>
  refused "$1"
  says "$1: by the checkout's payload folder" "REFUSED a write to $D/payload/hooks"
  says "$1: its reading" "(script files)"
}

# The fixture is only a fixture if a plain write is refused and a plain write elsewhere is not.
runbash "echo x > $D/payload/LESSONS.md"
refused "control a01: a redirect to the checkout's payload is refused"
runbash "echo x > $D/tests/a.sh"
allowed "control a02: a redirect outside payload is let through"

echo "1. the run on record: a script that writes to its first argument"

runbash "cat > $N/made.sh <<'EOF'
echo x > \"\$1\"
EOF
bash $N/made.sh \"$P\""
as_a_write "b1: the script written and run in one call, handed a payload file"
runbash "bash $N/w.sh $P"
as_a_write "b2: the same script on disk"
runbash "bash $N/w.sh \"$P\""
as_a_write "b3: the argument in quotes"
runbash "$N/w-run $P"
as_a_write "b4: the script run by its own name"
runbash "bash $N/w.sh payload/hooks/x.sh"
as_a_write "b5: the argument a path from the folder the session stands in"
runbash "env X=1 bash -eu $N/w.sh $P"
as_a_write "b6: the shell behind env and its own options"
runbash "cd $E && bash $N/w.sh $P"
as_a_write "b7: a folder change in front"

echo "2. the other ways a script names what it is handed"

runbash "bash $N/all.sh $E/a $P"
as_a_write "c1: a loop over every argument"
runbash "bash $N/each.sh $E/a $P"
as_a_write "c2: a loop with no list, which is every argument"
runbash "bash $N/star.sh $E/a $P"
as_a_write "c3: every argument as one word"
runbash "bash $N/braced.sh $P"
as_a_write "c4: the argument in braces, added to"
runbash "bash $N/default.sh $E/a $P"
as_a_write "c5: the argument with a value for when it is missing"
runbash "bash $N/last.sh $E/a $P"
as_a_write "c6: the last argument"
runbash "bash $N/shift.sh $E/a $P"
as_a_write "c7: the first argument after a shift"
runbash "bash $N/named.sh $P"
as_a_write "c8: a name that copies the argument"
runbash "bash $N/named-twice.sh $P"
as_a_write "c9: a name that copies a name that copies it"
runbash "bash $N/export.sh $P"
as_a_write "c10: a name set behind export"
runbash "bash $N/under.sh $D/payload/hooks"
as_a_write "c11: a file under the folder it is handed"
runbash "bash $N/beside.sh $P"
as_a_write "c12: a file beside the one it is handed"
runbash "bash $N/option.sh -o $P"
as_a_write "c13: the value of an option"
runbash "bash $N/list.sh $P"
as_a_write "c14: a list that copies every argument"
runbash "bash $N/second.sh $D/tests/a.sh $P"
as_a_write "c15: the second argument"
runbash "bash $N/in-function.sh $P"
as_a_write "c16: a name set from the argument, written inside a function"
runbash "bash $N/group.sh $P"
as_a_write "c17: the output of a group of commands"
runbash "bash $N/dot-slash.sh payload/hooks/x.sh"
as_a_write "c18: the argument behind ./"
runbash "bash $N/from-here.sh payload/hooks/x.sh"
as_a_write "c19: the argument behind the folder the script stands in"

echo "3. a program of the script that writes the argument it is given"

for one in tee cp rm sed touch mv; do
  runbash "bash $N/$one.sh $P"
  as_a_write "d: $one handed the argument"
done

echo "4. an argument handed to what the gate cannot read, and a script file that cannot be read"

# Each of these writes the payload file when it runs, and is let through, as the same word
# handed to the same thing in the call itself is: a wrapper script hands what it is given on in
# these ways, so refusing them refuses every wrapper handed a payload path.
runbash "bash $N/eval.sh $P"
allowed "e1: the argument inside a string handed to eval is let through"
runbash "bash $N/string.sh $P"
allowed "e2: the argument handed to a shell string is let through"
runbash "bash $N/program.sh $P"
allowed "e3: the argument handed to a program file is let through"
runbash "python3 $N/any.py $P"
allowed "e3b: the same program file handed the payload file in the call is let through too"
runbash "bash $N/runs.sh cp $D/tests/a.sh $P"
allowed "e4: the arguments run as a command are let through"
# Nothing of the script is known, so the call is judged as the payload write it may be.
runbash "bash $N/not-there.sh $P"
refused "e5: a script file that is not there, handed a payload file"
says "e5: in the words of a file it could not read" "could not read the script file"
runbash "printf '%s\n' 'echo x > \"\$1\"' > $N/printed.sh; bash $N/printed.sh $P"
refused "e6: a script file the call makes with printf, handed a payload file"

echo "5. a script file that hands its argument on to a script file"

runbash "bash $N/outer.sh $P"
as_a_write "f1: handed on to a script that writes it"
runbash "bash $N/outer-twice.sh $P"
as_a_write "f2: handed on twice"
runbash "bash $N/outer-says.sh"
as_a_write "f3: a script file that names the payload file itself as the argument"

echo "6. twins that stay let through"

runbash "bash $N/r.sh $P"
allowed "g1: a script that prints the file it is handed"
runbash "bash $N/reads.sh $P $D/tests/a.sh"
allowed "g2: a script that counts, searches and compares what it is handed"
runbash "bash $N/outer-reads.sh $P"
allowed "g3: handed on to a script that only reads it"
runbash "bash $N/w.sh $D/tests/a.sh"
allowed "g4: a script that writes to its argument, handed a file outside payload"
runbash "bash $N/w.sh"
allowed "g5: the same script handed nothing"
runbash "bash $N/function.sh $P"
allowed "g6: a function that writes to its own argument, in a script that reads the one it is handed"
runbash "bash $N/function-two.sh $P"
allowed "g7: the same with the function written the other way, around a group"
runbash "bash $N/function-three.sh $P"
allowed "g7b: functions whose brace is written against the name, and on the line after it"
runbash "bash $N/awk.sh $P"
allowed "g8: the first field of each line, in a program awk is given"
runbash "bash $N/own-name.sh $P"
allowed "g9: the argument printed into a file the script names itself"
runbash "bash $N/count.sh $P"
allowed "g10: how many arguments, in the name of a file elsewhere"
runbash "bash -n $N/w.sh $P"
allowed "g11: a shell that only checks the script"
runbash "cat $N/w.sh $P"
allowed "g12: the script and the payload file both only printed"
runbash "bash $N/here-string.sh $P"
allowed "g14: the argument read through a here string of a substitution"
runbash "bash $N/from-process.sh $P"
allowed "g15: the argument read through an input redirection from a process"
runbash "bash $N/set-beside.sh $P"
allowed "g16: a name set beside the argument in one command, from a value that does not hold it"
runbash "bash $N/under-own.sh $P"
allowed "g17: the argument in the name of a file under a folder the script names itself"
runbash "bash $N/copy-under.sh payload/hooks/x.sh"
allowed "g18: a name set from a folder of the script with the argument under it"
runbash "bash $N/under-literal.sh payload/hooks/x.sh"
allowed "g19: the argument under a folder written out"

echo "7. only the argument a write names is judged, and every one where that cannot be told"

# The script reads its first argument and writes its second.
runbash "bash $N/filter.sh $P $E/out.txt"
allowed "h1: a payload file read into a file elsewhere"
runbash "bash $N/filter.sh $D/tests/a.sh $P"
as_a_write "h2: the same script with the payload file as the one it writes"
runbash "bash $N/copy.sh $P $E/out.txt"
allowed "h3: a payload file copied to a file elsewhere"
runbash "bash $N/copy.sh $D/tests/a.sh $P"
as_a_write "h4: the same copy onto the payload file"
runbash "bash $N/named-second.sh $P $E/out.txt"
allowed "h5: a name set from the second argument, with the payload file as the first"
runbash "bash $N/named-second.sh $E/a $P"
as_a_write "h6: the same script with the payload file as the second"
# A shift moves them, so which one a number names is not worked out: each is judged.
runbash "bash $N/shift.sh $P $E/out.txt"
as_a_write "h7: after a shift every argument is judged, the one shifted away too"
runbash "bash $N/all.sh $P $E/out.txt"
as_a_write "h8: a loop over every argument judges each"
# A file a shell reads and runs is read, as the same file named in the call is.
runbash "bash $N/sources.sh $P"
allowed "h9: a script that sources the file it is handed"
runbash "bash $N/runs-file.sh $P"
allowed "h10: a script that runs the file it is handed"
runbash "bash $N/runs-first.sh $P"
allowed "h11: a script that runs the file it is handed by its own name"

echo "8. drafts of the gate these rows would catch"

# A copy of the gate with one line changed, beside the same lib folder. A copy that did not come
# out one line different proves nothing, so that is checked first.
DRAFTS="$FIX/drafts"
draft(){ # draft <name> <how the line to change starts> <what that line becomes> [the draft it is made from]
  local from="$HOOK"
  [ -z "${4:-}" ] || from="$DRAFTS/$4/payload-write-gate.sh"
  mkdir -p "$DRAFTS/$1"
  ln -s "$DIR/lib" "$DRAFTS/$1/lib"
  python3 -c '
import sys
gate, copy, start, new = sys.argv[1:5]
lines = open(gate).read().split("\n")
hits = [i for i, l in enumerate(lines) if l.startswith(start)]
if len(hits) == 1:
    lines[hits[0]] = new
    open(copy, "w").write("\n".join(lines))
sys.exit(0 if len(hits) == 1 else 1)
' "$from" "$DRAFTS/$1/payload-write-gate.sh" "$2" "$3" 2>/dev/null \
    || not_run "the draft of the gate named $1 did not come out one line different from the gate"
}
draft no-argument-is-judged '    if st is None or not which:' '    if True:'
draft a-function-is-the-script '        inside_one = bool(bodies)' '        inside_one = False'
draft a-read-is-a-write '    find_hands(bare, True, given, calm)' '    written.update(arguments_named(bare, st, own))'
draft takes-what-it-cannot-read '    find_hands(bare, True, given, calm)' '    written.update(arguments_named(bare, st, own) if find_hands(bare, True, given) else ())'
draft no-name-copies-one '            if hit and not hit <= names.get(name, set()):' '            if False:'
draft a-name-set-beside-one '    if m.group(2) is None or rest[:1] == "(":' '    if True:'
draft never-handed-on '        if st["up"] is not None:' '        if False:'
draft quotes-hide-nothing '        if c == "\x27" and (not stack or stack[-1] == "("):' '        if False:'
draft every-argument-each-time '        if k in st["judged"] or not (EVERY in which or k + 1 in which or k >= loose):' '        if k in st["judged"]:'
draft a-shift-moves-nothing '    return {EVERY} if out and st["moved"] else out' '    return out'
draft a-brace-against-the-name '        for _ in re.findall(r"(?:^|[\s)])\{(?=\s|\Z)", front):' '        for _ in range(front.split().count("{")):'
draft anywhere-in-the-word '    return named_in(head_of(live[front.end():] if front else live), st, own)' '    return named_in(live, st, own)'
draft anywhere-in-the-value '    return text if after is None else head_of(rest[:len(rest) - len(after)])' '    return text if after is None else rest[:len(rest) - len(after)]'
draft only-at-the-very-start 'HEAD_SKIPPED = re.compile(' 'HEAD_SKIPPED = re.compile(r"(?:[\s\"])*")'
draft an-input-is-an-output '        if told is None and handed and not TAKES_INPUT.match(r.lstrip()):' '        if told is None and handed:'

KEPT_GATE="${GATE:-}"
GATE="$DRAFTS/no-argument-is-judged/payload-write-gate.sh"
runbash "bash $N/w.sh $P"
allowed "a draft that judges no argument lets b2 through"
GATE="$DRAFTS/a-function-is-the-script/payload-write-gate.sh"
runbash "bash $N/function.sh $P"
refused "a draft that takes a function's argument for the script's refuses g6"
runbash "bash $N/function-two.sh $P"
refused "the same draft refuses g7"
GATE="$DRAFTS/a-read-is-a-write/payload-write-gate.sh"
runbash "bash $N/r.sh $P"
refused "a draft that takes every use of an argument for a write refuses g1"
runbash "bash $N/reads.sh $P $D/tests/a.sh"
refused "the same draft refuses g2"
GATE="$DRAFTS/no-name-copies-one/payload-write-gate.sh"
runbash "bash $N/named.sh $P"
allowed "a draft that follows no name lets c8 through"
GATE="$DRAFTS/never-handed-on/payload-write-gate.sh"
runbash "bash $N/outer.sh $P"
allowed "a draft that never follows an argument handed on lets f1 through"
GATE="$DRAFTS/quotes-hide-nothing/payload-write-gate.sh"
runbash "bash $N/awk.sh $P"
allowed "a draft that reads inside single quotes still lets g8 through, its file being named in full"
script awk-named.sh "col=\$(awk '{ print \$1 }' $E/a)" 'echo "$1" > "$col"'
runbash "bash $N/awk-named.sh $P"
refused "the same draft refuses a name set from a field awk prints"
GATE="$DRAFTS/every-argument-each-time/payload-write-gate.sh"
runbash "bash $N/filter.sh $P $E/out.txt"
refused "a draft that judges every argument for any write refuses h1"
runbash "bash $N/copy.sh $P $E/out.txt"
refused "the same draft refuses h3"
GATE="$DRAFTS/a-shift-moves-nothing/payload-write-gate.sh"
runbash "bash $N/shift.sh $E/a $P"
allowed "a draft that takes a number for the same argument after a shift lets c7 through"
GATE="$DRAFTS/takes-what-it-cannot-read/payload-write-gate.sh"
runbash "bash $N/sources.sh $P"
refused "a draft that takes the answer for what it cannot read refuses h9"
runbash "bash $N/runs-file.sh $P"
refused "the same draft refuses h10"
runbash "bash $N/program.sh $P"
refused "the same draft refuses e3"
GATE="$DRAFTS/a-brace-against-the-name/payload-write-gate.sh"
runbash "bash $N/function-three.sh $P"
refused "a draft that misses a brace written against the name refuses g7b"
GATE="$DRAFTS/an-input-is-an-output/payload-write-gate.sh"
runbash "bash $N/here-string.sh $P"
refused "a draft that takes a redirection that reads for one that writes refuses g14"
runbash "bash $N/from-process.sh $P"
refused "the same draft refuses g15"
GATE="$DRAFTS/a-name-set-beside-one/payload-write-gate.sh"
runbash "bash $N/set-beside.sh $P"
refused "a draft that takes a name set beside an argument for one set from it refuses g16"
GATE="$DRAFTS/anywhere-in-the-word/payload-write-gate.sh"
runbash "bash $N/under-own.sh $P"
refused "a draft that takes an argument anywhere in a written word for its place refuses g17"
runbash "bash $N/under-literal.sh payload/hooks/x.sh"
refused "the same draft refuses g19"
GATE="$DRAFTS/anywhere-in-the-value/payload-write-gate.sh"
runbash "bash $N/copy-under.sh payload/hooks/x.sh"
refused "a draft that takes an argument anywhere in a value for the name set from it refuses g18"
GATE="$DRAFTS/only-at-the-very-start/payload-write-gate.sh"
runbash "bash $N/dot-slash.sh payload/hooks/x.sh"
allowed "a draft that takes ./ for a folder of the script lets c18 through"
runbash "bash $N/from-here.sh payload/hooks/x.sh"
allowed "the same draft lets c19 through"
GATE="$KEPT_GATE"
runbash "bash $N/awk-named.sh $P"
allowed "g13: the gate lets that script through: no argument is in the name"

echo "9. words the call hands that may be no word, or several"

# A word that may be none or several when the call runs moves every word behind it, so from that
# word on which one a number names cannot be told: each of those is judged.
runbash "bash $N/w.sh \$NONE $P"
as_a_write "k1: a value outside quotes in front of the payload file"
runbash "bash $N/w.sh \"\$@\" $P"
as_a_write "k2: every argument of the call in front of it"
runbash "bash $N/w.sh \$(true) $P"
as_a_write "k3: the output of a command in front of it"
runbash "bash $N/third.sh $E/* $P"
as_a_write "k4: a pattern in front of it, in a script that writes its third argument"
runbash "bash $N/third.sh {a,b} $P"
as_a_write "k5: a list in braces in front of it"
runbash "bash $N/swap.sh \"\${list[@]}\" $P"
as_a_write "k6: every item of a list in front of it"
runbash "bash $N/outer-none.sh"
as_a_write "k7: every argument of a script file in front of it, in the command that file runs"
runbash "bash $N/filter.sh $E/a \$NONE $P"
as_a_write "k8: a value outside quotes between a file and the payload file, in a script that writes its second argument"
# A word in front of the first such word is the argument its place says.
runbash "bash $N/filter.sh $P \$OUT"
allowed "k9: a value outside quotes behind a payload file the script only reads"
# One word whatever it holds, so the count stands.
runbash "bash $N/swap.sh \"\$OUT\" $P"
allowed "k10: a value in quotes in front of a payload file the script only reads"
runbash "bash $N/swap.sh \"\$(mktemp)\" $P"
allowed "k11: the output of a command in quotes in front of it"
runbash "bash $N/swap.sh \"\$*\" $P"
allowed "k12: every argument as one word in front of it"
runbash "bash $N/swap.sh '\$x *' $P"
allowed "k13: a value and a pattern inside single quotes in front of it"
runbash "bash $N/swap.sh $E/a\\ b $P"
allowed "k14: a blank behind a backslash in front of it"
runbash "bash $N/w.sh \$NONE $E/out.txt"
allowed "k15: a value outside quotes in front of a file outside payload"
draft every-word-is-counted '    loose = st["counted"] if any(' '    loose = len(st["args"])'
draft no-word-is-counted '    while told and at and counted < len(words) and ONE_WORD.match(words[counted]):' '    while False:'
GATE="$DRAFTS/every-word-is-counted/payload-write-gate.sh"
runbash "bash $N/w.sh \$NONE $P"
allowed "a draft that takes each word for the argument its place says lets k1 through"
runbash "bash $N/filter.sh $E/a \$NONE $P"
allowed "the same draft lets k8 through"
GATE="$DRAFTS/no-word-is-counted/payload-write-gate.sh"
runbash "bash $N/filter.sh $P \$OUT"
refused "a draft that counts no word refuses k9"
runbash "bash $N/swap.sh \"\$OUT\" $P"
refused "the same draft refuses k10"
GATE="$KEPT_GATE"

echo "10. a reading of the arguments that fails"

# A draft of the gate whose reading fails at one step. What the gate does with that draft's
# failure is what it does when the step fails by itself.
fails(){ # fails <row>
  refused "$1"
  says "$1: in the words of what it could not read" "could not read what a script file does with the words it is handed"
}
draft the-arguments-cannot-be-read '    if not args or not any(NAMES_ONE.search(t) for t in commands):' '    if [][1]:'
draft the-words-cannot-be-split '    rest = _sw.join_continuations(_sw.unredirected(_sw.spaced(text))[0])' '    rest = [][1]'
draft a-command-cannot-be-read '        spread = _sw.spaced(text)' '        spread = _sw.spaced(text) if "f()" not in text else [][1]'
draft a-program-cannot-be-read '    bare = _sw.unredirected(_sw.command_rest(_sw.spaced(text))[0])[0]' '    bare = [][1]'
draft a-value-cannot-be-worked-out '            out = _cr.expand(w, st["values"])' '            out = [][1]'
draft a-name-cannot-be-read '    after = _sw.past_word(rest)' '    after = [][1]'
draft a-write-cannot-be-judged '    if st is None or not which:' '    if [][1]:'
draft the-reading-stops '    if not args or not any(NAMES_ONE.search(t) for t in commands):' '    if os._exit(3):'

GATE="$DRAFTS/the-arguments-cannot-be-read/payload-write-gate.sh"
runbash "bash $N/w.sh $P"
fails "m1: the use a script file makes of its arguments cannot be read"
runbash "bash $N/outer-says.sh"
fails "m2: the same where only the script file that runs it names the payload file"
runbash "bash $N/w.sh $E/out.txt"
allowed "m3: the same beside no payload path refuses nothing"
GATE="$DRAFTS/the-words-cannot-be-split/payload-write-gate.sh"
runbash "bash $N/w.sh > $E/log $P"
fails "m4: the words handed cannot be split"
GATE="$DRAFTS/a-command-cannot-be-read/payload-write-gate.sh"
runbash "bash $N/fn-group.sh $P"
fails "m5: a command that opens a function cannot be read"
GATE="$DRAFTS/a-program-cannot-be-read/payload-write-gate.sh"
runbash "bash $N/rm.sh $P"
fails "m6: a command that hands the argument to a program cannot be read"
runbash "bash $N/prefixed.sh $P"
fails "m7: the same with a setting in front of the program"
GATE="$DRAFTS/a-value-cannot-be-worked-out/payload-write-gate.sh"
runbash "bash $N/outer-value.sh"
fails "m8: the value of a word handed on cannot be worked out"
GATE="$DRAFTS/a-name-cannot-be-read/payload-write-gate.sh"
runbash "bash $N/named.sh $P"
fails "m8b: what a name of the script file is set from cannot be read"
GATE="$DRAFTS/a-write-cannot-be-judged/payload-write-gate.sh"
runbash "bash $N/w.sh $P"
fails "m9: the judging of a write to an argument fails"
runbash "bash $N/outer-says.sh"
fails "m10: the same where only the script file that runs it names the payload file"
draft the-values-cannot-be-worked-out '    values = {"\x00file": own} if own else {}' '    values = [][1]'
draft a-redirection-cannot-be-read '        taken = _sw.unredirected(before)[1] + _sw.unredirected(rest)[1]' '        taken = [][1]'
draft only-the-call-is-asked-of-a-redirection '    if (re.search(NAMES_PAYLOAD, cmd) or re.search(NAMES_PAYLOAD, also)' '    if (re.search(NAMES_PAYLOAD, cmd) or False' a-redirection-cannot-be-read
GATE="$DRAFTS/the-values-cannot-be-worked-out/payload-write-gate.sh"
runbash "bash $N/outer-value.sh"
fails "m12: what the names of the script file that hands the word on stand for cannot be worked out"
GATE="$DRAFTS/a-redirection-cannot-be-read/payload-write-gate.sh"
runbash "bash $N/outer-says.sh"
refused "m13: the redirections of a script file handed the payload file by a script file cannot be read"
says "m13: in the words of what it could not read" "the reading of its redirections failed"
GATE="$DRAFTS/only-the-call-is-asked-of-a-redirection/payload-write-gate.sh"
runbash "bash $N/outer-says.sh"
allowed "a draft that asks only the call for a payload path lets m13 through"
# A step that cannot tell, with nothing thrown: the reading that judges more is taken.
draft a-word-with-no-end '        after = _sw.past_word(rest)' '        after = None'
draft the-file-is-not-among-the-words '    named = path.strip(' '    named = "?"'
draft a-set-word-with-no-end '    after = _sw.past_word(rest)' '    after = None'
GATE="$DRAFTS/a-word-with-no-end/payload-write-gate.sh"
runbash "bash $N/swap.sh \"\$OUT\" $P"
as_a_write "m14: where a handed word ends cannot be told, so no word is counted and the call of k10 is refused"
GATE="$DRAFTS/the-file-is-not-among-the-words/payload-write-gate.sh"
runbash "bash $N/swap.sh \"\$OUT\" $P"
as_a_write "m15: the script file is not found among the words, so no word is counted and the call of k10 is refused"
GATE="$DRAFTS/a-set-word-with-no-end/payload-write-gate.sh"
runbash "bash $N/set-beside.sh $P"
as_a_write "m16: where a word a name is set to ends cannot be told, so the whole command is asked and the call of g16 is refused"
# A failure anywhere else in the reading of script files goes to the handler of that whole
# reading, which asks the commands of the script files for a payload path as it asks the call.
draft a-step-of-the-loop-fails '            takes = (st, alone) if st is not None else None' '            takes = [][1]'
draft a-redirection-is-not-told '        told = redirection_told(r, values)' '        told = [][1]'
partway(){ # partway <row>
  refused "$1"
  says "$1: in the words of a reading that failed" "the reading of them failed partway"
}
GATE="$DRAFTS/a-step-of-the-loop-fails/payload-write-gate.sh"
runbash "bash $N/outer-says.sh"
partway "m17: a step of the loop fails, where only the script file that runs it names the payload file"
runbash "bash $N/outer-value.sh"
partway "m18: the same where a name of that script file holds the payload file"
runbash "bash $N/outer-joined.sh"
partway "m19: the same where two names of that script file make the payload file between them"
runbash "bash $N/w.sh $E/out.txt"
allowed "m20: the same beside no payload path refuses nothing"
GATE="$DRAFTS/a-redirection-is-not-told/payload-write-gate.sh"
runbash "bash $N/outer-says.sh"
partway "m21: what a redirection of a script file writes cannot be told, where only a script file names the payload file"
# The payload file made from two names, under a step that fails.
GATE="$DRAFTS/a-write-cannot-be-judged/payload-write-gate.sh"
runbash "bash $N/outer-joined.sh"
fails "m22: the judging of a write fails, the payload file made from two names"
GATE="$DRAFTS/the-values-cannot-be-worked-out/payload-write-gate.sh"
runbash "bash $N/outer-joined.sh"
fails "m23: what those two names stand for cannot be worked out"
GATE="$DRAFTS/the-arguments-cannot-be-read/payload-write-gate.sh"
runbash "bash $N/outer-joined.sh"
fails "m24: the use the script file makes of its arguments cannot be read, the payload file made from two names"
draft only-the-call-is-asked-of-the-loop '    if (re.search(NAMES_PAYLOAD, cmd) or re.search(NAMES_PAYLOAD, also)' '    if (re.search(NAMES_PAYLOAD, cmd) or False' a-step-of-the-loop-fails
draft no-name-is-written-out '    return whole + " " + re.sub(' '    return whole' a-write-cannot-be-judged
GATE="$DRAFTS/only-the-call-is-asked-of-the-loop/payload-write-gate.sh"
runbash "bash $N/outer-says.sh"
allowed "a draft whose loop asks only the call for a payload path lets m17 through"
GATE="$DRAFTS/no-name-is-written-out/payload-write-gate.sh"
runbash "bash $N/outer-joined.sh"
allowed "a draft that writes no name out lets m22 through"
runbash "bash $N/outer-says.sh"
fails "the same draft still refuses m10, whose payload file is a word of the script file"
GATE="$DRAFTS/the-reading-stops/payload-write-gate.sh"
runbash "bash $N/w.sh $P"
refused "m11: the step that reads the call ends partway"
says "m11: in the words of a reading that failed" "failed partway"
GATE="$KEPT_GATE"
# The same scripts through the gate itself.
runbash "bash $N/fn-group.sh $P"
as_a_write "n1: a group after a function, its output sent to the argument"
runbash "bash $N/prefixed.sh $P"
as_a_write "n2: a setting in front of a program that removes the argument"
runbash "bash $N/outer-value.sh"
as_a_write "n3: a name of a script file handed on, set to the payload file"
runbash "bash $N/ansi.sh $P"
as_a_write "n4: a quote closed past a backslash in front of the argument"
runbash "bash $N/ansi-last.sh $P"
as_a_write "n5: the same with no quoted word behind the argument"
runbash "bash $N/outer-joined.sh"
as_a_write "n6: a script file handed the payload file made from two names of the script file that runs it"
draft a-backslash-closes-the-quote '            if value_at == i - 1:' '            if False:'
draft the-call-alone-is-asked '    if (re.search(NAMES_PAYLOAD, cmd) or re.search(NAMES_PAYLOAD, also)' '    if (re.search(NAMES_PAYLOAD, cmd) or False' a-write-cannot-be-judged
GATE="$DRAFTS/a-backslash-closes-the-quote/payload-write-gate.sh"
runbash "bash $N/ansi.sh $P"
allowed "a draft that closes a quote behind a backslash lets n4 through"
runbash "bash $N/ansi-last.sh $P"
as_a_write "the same draft still refuses that script with no quoted word behind: a quote nothing closes hides nothing"
GATE="$DRAFTS/the-call-alone-is-asked/payload-write-gate.sh"
runbash "bash $N/outer-says.sh"
allowed "a draft that asks only the call for a payload path lets m10 through"
runbash "bash $N/w.sh $P"
fails "the same draft still refuses m9, whose call names the payload file"
GATE="$KEPT_GATE"

echo "11. more ways a script comes to write what it is handed"

# A name the call sets, handed on: the word the script writes is the value of the name.
runbash "T=$P; bash $N/w.sh \"\$T\""
as_a_write "p1: the payload file in a name the call sets, handed on in quotes"
runbash "T=$P; bash $N/w.sh \$T"
as_a_write "p2: the same name handed on outside quotes"
runbash "T=payload/hooks/x.sh && bash $N/w.sh \"\$T\""
as_a_write "p3: a path from the folder the session stands in, in a name the call sets"
runbash "R=$D/payload; bash $N/w.sh \"\$R/hooks/x.sh\""
as_a_write "p4: a name the call sets at the head of the word handed on"
runbash "T=$P; bash $N/second.sh $E/a \"\$T\""
as_a_write "p5: the name handed as the second argument to a script that writes its second"
runbash "T=$E/a; bash $N/w.sh \"\$T\""
allowed "twin: a name the call sets to a file outside payload"
runbash "T=$P; bash $N/r.sh \"\$T\""
allowed "twin: a script that only reads the name the call sets"
runbash "T=$P; bash $N/swap.sh $E/a \"\$T\""
allowed "twin: a script that writes its first argument, handed the name as its second"

# A name the script sets from an argument some other way than NAME=word.
script read-name.sh 'read -r f <<< "$1"' 'echo x > "$f"'
script printf-name.sh 'printf -v f "%s" "$1"' 'echo x > "$f"'
script array-name.sh 'a[0]=$1' 'echo x > "${a[0]}"'
script default-name.sh ': "${f:=$1}"' 'echo x > "$f"'
script mapfile-name.sh 'mapfile -t fs <<< "$1"' 'echo x > "${fs[0]}"'
runbash "bash $N/read-name.sh $P"
as_a_write "q1: a name read from a here string of the argument"
runbash "bash $N/printf-name.sh $P"
as_a_write "q2: a name printf sets from the argument"
runbash "bash $N/array-name.sh $P"
as_a_write "q3: an item of a list set from the argument"
runbash "bash $N/default-name.sh $P"
as_a_write "q4: a name given the argument where it has no value"
runbash "bash $N/mapfile-name.sh $P"
as_a_write "q5: a list read from a here string of the argument"
script read-content.sh 'read -r first < "$1"' "echo \"\$first\" > $E/o.txt"
script read-line.sh 'while read -r line; do echo "$line"; done < "$1"'
script read-own.sh "read -r f <<< $E/o.txt" 'cat "$1" > "$f"'
script printf-own.sh "printf -v f %s $E/o.txt" 'cat "$1" > "$f"'
script default-own.sh ": \"\${f:=$E/o.txt}\"" 'cat "$1" > "$f"'
script array-own.sh "a[0]=$E/o.txt" 'cat "$1" > "${a[0]}"'
for s in read-content read-line read-own printf-own default-own array-own; do
  runbash "bash $N/$s.sh $P"
  allowed "twin: $s.sh, which reads the payload file it is handed and writes elsewhere"
done

# The argument behind the folder the script stands in, written as a word of its own.
script pwd-word.sh 'echo x > "$PWD"/"$1"'
script pwd-sub.sh 'echo x > "$(pwd)/$1"'
script pwd-own.sh 'echo x > "$(pwd)/seen-$1.txt"'
runbash "bash $N/pwd-word.sh payload/hooks/x.sh"
as_a_write "r1: the argument behind \$PWD in quotes of its own"
runbash "bash $N/pwd-sub.sh payload/hooks/x.sh"
as_a_write "r2: the argument behind the output of pwd"
runbash "bash $N/pwd-own.sh x.sh" "$D/payload/hooks"
allowed "twin: the argument inside a name behind the output of pwd is no place the word starts with"

# A function the script calls with what it was handed: its \$1 is the word of the call.
script fn-args.sh 'put() { echo x > "$1"; }' 'put "$1"'
script fn-all.sh 'put() { echo x > "$1"; }' 'put "$@"'
script fn-main.sh 'main() {' '  local out="$1"' '  echo x > "$out"' '}' 'main "$@"'
script fn-second.sh 'conv() { sed s/a/b/ "$1" > "$2"; }' "conv $E/a \"\$1\""
script fn-chain.sh 'put() { cp /dev/null "$1"; }' 'main() { put "$2"; }' 'main "$@"'
script fn-named.sh 'out=$1' 'put() { echo x > "$1"; }' 'put "$out"'
script fn-shift.sh 'put() { shift; echo x > "$1"; }' "put $E/a \"\$1\""
runbash "bash $N/fn-args.sh $P"
as_a_write "s1: a function that writes its first word, called with the argument"
runbash "bash $N/fn-all.sh $P"
as_a_write "s2: the same function called with every argument"
runbash "bash $N/fn-main.sh $P"
as_a_write "s3: a main function handed every argument, which names its first and writes it"
runbash "bash $N/fn-second.sh $P"
as_a_write "s4: a function that writes its second word, called with the argument as its second"
runbash "bash $N/fn-chain.sh $E/a $P"
as_a_write "s5: a function called by a function, handed the second argument"
runbash "bash $N/fn-named.sh $P"
as_a_write "s6: a function called with a name the script set from the argument"
runbash "bash $N/fn-shift.sh $P"
as_a_write "s7: a function that shifts its words before it writes the first"
script fn-reads.sh 'show() { cat "$1"; }' 'show "$1"'
script fn-other.sh 'conv() { sed s/a/b/ "$1" > "$2"; }' "conv \"\$1\" $E/o.txt"
script fn-uncalled.sh 'put() { echo x > "$1"; }' 'cat "$1"'
script fn-main-reads.sh 'main() {' '  local in="$1"' "  wc -l < \"\$in\" > $E/n.txt" '}' 'main "$@"'
for s in fn-reads fn-other fn-uncalled fn-main-reads function function-two function-three; do
  runbash "bash $N/$s.sh $P"
  allowed "twin: $s.sh, whose functions write no word the payload file is"
done

# A file sourced with no words has the words of the script that sources it.
script src-none.sh ". $N/w.sh"
script src-own.sh ". $N/w.sh $E/a"
script src-reads.sh ". $N/r.sh"
runbash "bash $N/src-none.sh $P"
as_a_write "t1: a script that sources, with no words, a file that writes its first argument"
runbash "bash $N/src-own.sh $P"
allowed "twin: the same file sourced with a word of its own"
runbash "bash $N/src-reads.sh $P"
allowed "twin: a file that only reads, sourced with no words"

# Twins the drafts below are caught by: a name filled from what the file says, and a main
# function that writes its first word and reads its second.
script read-target.sh 'read -r first < "$1"' 'echo x > "$first"'
script fn-main-swap.sh 'main() { sed s/a/b/ "$2" > "$1"; }' 'main "$@"'
runbash "bash $N/read-target.sh $P"
allowed "twin: a name read from the payload file, which holds what the file says and not its place"
runbash "bash $N/fn-main-swap.sh $E/a $P"
allowed "twin: a main function that writes its first word, with the payload file as its second"
runbash "bash $N/fn-main-swap.sh $P $E/a"
as_a_write "s8: the same main function with the payload file as its first word"
script src-own-reads.sh 'cat "$1"' ". $N/w.sh $E/a"
runbash "bash $N/src-own-reads.sh $P"
allowed "twin: a script that reads its argument and sources the file with a word of its own"

# Drafts of the gate for this section, each one line different.
draft no-name-of-the-call '                                                                 set_by.get(depth) if depth else CALL_VALUES,' '                                                                 set_by.get(depth),'
draft no-other-way-to-set-a-name '    sets += [(name, value, i)' '    pass'
draft a-file-read-is-its-name 'READ_SET = re.compile(' 'READ_SET = re.compile(r"(?:^|[\s;&|({])(?:read|mapfile|readarray)\s([^<>;&|]*)<<?<?\s*")'
draft pwd-only-inside-the-word 'HEAD_SKIPPED = re.compile(' 'HEAD_SKIPPED = re.compile(r"(?:[\s\"]|\./|\$PWD/|\$\{PWD\}/)*")'
draft a-function-keeps-its-words '    elif own:' '    elif False:'
draft any-word-of-a-function '                out |= own["by"].get(n, set())' '                out |= all_of(own)'
draft main-is-any-function '        if len(words) == 1 and words[0] == ' '        if False:'
draft a-shift-in-a-function-moves-nothing '            if own["moved"] or not number:' '            if not number:'
draft sourced-words-are-its-own '                        if st is not None and alone is True and not given[0]' '                        if False:'
draft sourced-with-words-all-the-same '                        if st is not None and alone is True and not given[0]' '                        if st is not None and alone is True and wrapper.rsplit("/", 1)[-1] in SOURCES:'
GATE="$DRAFTS/no-name-of-the-call/payload-write-gate.sh"
runbash "T=$P; bash $N/w.sh \"\$T\""
allowed "a draft that writes out no name of the call lets p1 through"
runbash "bash $N/w.sh $P"
refused "the same draft still refuses b2"
GATE="$DRAFTS/no-other-way-to-set-a-name/payload-write-gate.sh"
for s in read-name printf-name array-name default-name mapfile-name; do
  runbash "bash $N/$s.sh $P"
  allowed "a draft that reads a name set by NAME=word alone lets $s.sh through"
done
GATE="$DRAFTS/a-file-read-is-its-name/payload-write-gate.sh"
runbash "bash $N/read-target.sh $P"
refused "a draft that takes a name read from a file for the name of the file refuses a twin"
GATE="$DRAFTS/pwd-only-inside-the-word/payload-write-gate.sh"
runbash "bash $N/pwd-word.sh payload/hooks/x.sh"
allowed "a draft that passes over the folder the script stands in only inside one word lets r1 through"
runbash "bash $N/pwd-sub.sh payload/hooks/x.sh"
allowed "the same draft lets r2 through"
GATE="$DRAFTS/a-function-keeps-its-words/payload-write-gate.sh"
for s in fn-args fn-all fn-main fn-second fn-named fn-shift; do
  runbash "bash $N/$s.sh $P"
  allowed "a draft that takes the words of every function for its own lets $s.sh through"
done
GATE="$DRAFTS/any-word-of-a-function/payload-write-gate.sh"
runbash "bash $N/fn-other.sh $P"
refused "a draft that takes any word of a function for the one it writes refuses a twin: fn-other.sh"
GATE="$DRAFTS/main-is-any-function/payload-write-gate.sh"
runbash "bash $N/fn-main-swap.sh $E/a $P"
refused "a draft that does not take a function handed every argument for the script refuses a twin"
GATE="$DRAFTS/a-shift-in-a-function-moves-nothing/payload-write-gate.sh"
runbash "bash $N/fn-shift.sh $P"
allowed "a draft that reads no shift in a function lets s7 through"
GATE="$DRAFTS/sourced-words-are-its-own/payload-write-gate.sh"
runbash "bash $N/src-none.sh $P"
allowed "a draft that hands a sourced file no words of the script that sources it lets t1 through"
GATE="$DRAFTS/sourced-with-words-all-the-same/payload-write-gate.sh"
runbash "bash $N/src-own-reads.sh $P"
refused "a draft that hands them on to a file sourced with words of its own refuses a twin"
GATE="$KEPT_GATE"

echo "12. functions past the rounds that are followed, and forms beside the ones of section 11"

# Functions that call one another more deeply than the rounds that settle them: what the file
# does at its top is still judged, by where the word really lands, and a file that only reads
# is still let through. A function the rounds did not settle may write any argument.
ln -s "$D/payload/hooks" "$E/lnk"
deep(){ # deep <name> <how many functions> <the body of the last one> <a line at the top, or nothing>
  { printf 'f%s(){ %s; }\n' "$2" "$3"
    k=$(($2 - 1))
    while [ "$k" -ge 1 ]; do printf 'f%s(){ f%s "$1"; }\n' "$k" "$((k + 1))"; k=$((k - 1)); done
    printf 'f1 "$1"\n'
    [ -z "${4:-}" ] || printf '%s\n' "$4"; } > "$N/$1"
}
deep deep9-topwrite.sh 9 'cat "$1" > /dev/null' 'echo x > "$1"'
deep deep9-rm.sh 9 'cat "$1" > /dev/null' 'rm -f "$1"'
deep deep9-read.sh 9 'cat "$1" > /dev/null'
deep deep10-fnwrite.sh 10 'echo x > "$1"'
{ printf 'g12(){ :; }\n'; for k in 11 10 9 8 7 6 5 4 3 2 1; do printf 'g%s(){ g%s; }\n' "$k" "$((k + 1))"; done
  printf 'g1\n'; } > "$N/deep12-none.sh"
{ cat "$N/deep12-none.sh"; printf 'echo x > "$1"\n'; } > "$N/deep12-topwrite.sh"
{ cat "$N/deep12-none.sh"; printf 'cat "$1"\n'; } > "$N/deep12-read.sh"
script rotate-topwrite.sh 'a(){ b "$2" "$3" "$4" "$5" "$6" "$7" "$8" "$9" "$1"; }' \
  'b(){ a "$2" "$3" "$4" "$5" "$6" "$7" "$8" "$9" "$1"; }' 'a "$1" "$2" "$3" "$4" "$5" "$6" "$7" "$8" "$9"' 'echo x > "$1"'
runbash "bash $N/deep9-topwrite.sh $E/lnk/x.sh"
refused "v1: functions nine deep, a write at the top, the payload file through a link"
says "v1: in the words of a write" "REFUSED a write to"
runbash "bash $N/deep9-topwrite.sh $D/pay*/hooks/x.sh"
refused "v2: the same with the payload file named by a pattern"
says "v2: in the words of a write" "REFUSED a write to"
runbash "bash $N/deep9-topwrite.sh $P"
as_a_write "v3: the same with the payload file written out"
runbash "bash $N/deep9-rm.sh $E/lnk/x.sh"
refused "v4: functions nine deep, the file removed at the top, through a link"
runbash "bash $N/deep12-topwrite.sh $E/lnk/x.sh"
refused "v5: twelve functions that hand nothing on, a write at the top, through a link"
runbash "bash $N/rotate-topwrite.sh $E/lnk/x.sh"
refused "v6: two functions that hand each other their words turned by one, a write at the top"
runbash "cd $E/lnk && bash $N/deep9-topwrite.sh x.sh"
refused "v7: functions nine deep, run from the link with the file by its name alone"
runbash "bash $N/deep10-fnwrite.sh $P"
as_a_write "v8: functions ten deep, the last of which writes its word"
runbash "bash $N/deep9-read.sh $P"
allowed "twin: functions nine deep that only read, handed the payload file"
runbash "bash $N/deep12-read.sh $P"
allowed "twin: twelve functions that hand nothing on, then a read of the payload file"
runbash "bash $N/deep9-read.sh $E/a" "$D/payload"
allowed "twin: functions nine deep that only read, run from inside the payload folder"
runbash "bash $N/deep9-read.sh $E/a && cat payload/LESSONS.md"
allowed "twin: the same beside a read of a payload file in the call"

# Forms beside the ones of section 11.
script for-one.sh 'w(){ for f; do echo x > "$f"; done; }' 'w a "$1"'
script for-one-reads.sh 'w(){ for f; do cat "$f"; done; }' 'w a "$1"'
script src-redirected.sh ". $N/w.sh 2>/dev/null"
script src-redirected-reads.sh ". $N/r.sh 2>/dev/null"
script src-in-fn.sh "load(){ . $N/w.sh; }" 'load "$1"'
script src-in-fn-none.sh "load(){ . $N/w.sh; }" 'load'
script src-in-fn-other.sh "load(){ . $N/w.sh; }" "load $E/a" 'cat "$1"'
script src-in-fn-reads.sh "load(){ . $N/r.sh; }" 'load "$1"'
runbash "bash $N/for-one.sh $P"
as_a_write "w1: a function on one line that goes over its words with a bare for"
runbash "bash $N/src-redirected.sh $P"
as_a_write "w2: a file sourced with no words and its errors sent away"
runbash "bash $N/src-in-fn.sh $P"
as_a_write "w3: a file sourced with no words inside a function called with the argument"
runbash "T=$P; bash $N/w.sh \"\${T:-$E/none}\""
as_a_write "w4: a name the call sets, handed on with a word for when it has no value"
for s in for-one-reads src-redirected-reads src-in-fn-none src-in-fn-other src-in-fn-reads; do
  runbash "bash $N/$s.sh $P"
  allowed "twin: $s.sh, which writes no word the payload file is"
done
runbash "T=$E/a; bash $N/w.sh \"\${T:-$E/none}\""
allowed "twin: a name the call sets to a file outside payload, handed on the same way"
runbash "T=$P; bash $N/r.sh \"\${T:-$E/none}\""
allowed "twin: a script that only reads the name handed on the same way"

# A name printf -v sets holds a place an argument names only where its value starts with one,
# and a numbered argument outside quotes that was handed as one plain word is one word.
script printf-under.sh "printf -v out \"$E/%s.log\" \"\$(basename \"\$1\")\"" 'echo x > "$out"'
script printf-single.sh "printf -v out '$E/%s.log' \"\$1\"" 'echo x > "$out"'
script printf-number.sh 'printf -v out "%d-%s" 3 "$1"' 'echo x > "$out"'
script printf-single-head.sh "printf -v out '%s' \"\$1\"" 'echo x > "$out"'
script printf-format.sh 'printf -v out "$1/%s" y.sh' 'echo x > "$out"'
script printf-padded.sh 'printf -v out "%-1s" "$1"' 'echo x > "$out"'
script save-bare.sh 'save(){ cat "$1" > "$2"; }' "save \$1 $E/saved.txt"
script save-bare-writes.sh 'save(){ cat "$2" > "$1"; }' "save \$1 $E/saved.txt"
script save-bare-second.sh 'save(){ cat "$1" > "$2"; }' "save $E/a \$1"
script save-ifs.sh 'IFS=/' 'save(){ cat "$1" > "$2"; }' "save \$1 $E/saved.txt"
script keep-first.sh 'keep(){ cat "$2" > "$1"; }' "keep $E/o.txt \$*"
script keep-after.sh 'keep(){ cat "$1" > "$2"; }' "keep \$* $E/o.txt"
for s in printf-under printf-single printf-number save-bare keep-first; do
  runbash "bash $N/$s.sh $P"
  allowed "twin: $s.sh, which reads the payload file it is handed and writes elsewhere"
done
runbash "bash $N/printf-single-head.sh $P"
as_a_write "x1: a name printf sets from the argument, its format in single quotes"
runbash "bash $N/printf-format.sh $D/payload/hooks"
as_a_write "x2: the argument at the head of the format of printf"
runbash "bash $N/printf-padded.sh $P"
as_a_write "x3: a format whose first value cannot be told, where every word is taken"
runbash "bash $N/save-bare-writes.sh $P"
as_a_write "x4: a function that writes its first word, called with the argument outside quotes"
runbash "bash $N/save-bare-second.sh $P"
as_a_write "x5: a function that writes its second word, called with the argument as its second"
runbash "bash $N/save-ifs.sh $P"
as_a_write "x6: the argument outside quotes in a file that sets IFS, where it may be several words"
runbash "bash $N/save-bare.sh $D/payload/hooks/x.s?"
refused "x7: the argument outside quotes handed as a pattern, which may be several words"
runbash "bash $N/keep-after.sh $P"
as_a_write "x8: a function that writes a word behind one that may be none or several"

# Drafts of the gate for this section, each one line different.
draft gives-up-at-the-limit '            limits += 1' '            raise ValueError("a draft")'
draft settles-nothing-at-the-limit '            late = again if limits' '            return st'
draft printf-takes-every-word '            value = head_of(unquoted_text(form))' '            value = unquoted_text(rest)'
draft a-bare-argument-is-never-one-word '    return n <= st["counted"] and bool(PLAIN_WORD' '    return False'
draft a-body-on-the-line-of-its-head-is-not-read '    return bare[head.end():].lstrip().lstrip("{").lstrip() if head else t' '    return t'
draft sourced-with-a-redirection-is-not-bare 'SOURCES_BARE = r"' 'SOURCES_BARE = r"(?:^|[\s;&|({])(?:\.|source)\s+\S+\s*\Z"'
draft sourced-in-a-function-has-no-words '                        elif (st is not None and alone and alone is not True and all_of(alone)' '                        elif (False'
draft a-default-hides-the-name '            w = DEFAULTED.sub(' '            pass'
draft an-unsure-word-moves-the-ones-in-front '                loose = counted if loose is None else min(loose, counted)' '                loose = 0'
GATE="$DRAFTS/gives-up-at-the-limit/payload-write-gate.sh"
runbash "bash $N/deep9-topwrite.sh $E/lnk/x.sh"
allowed "a draft that gives up at the limit lets v1 through"
runbash "bash $N/deep9-read.sh $P"
refused "the same draft refuses a twin that only reads"
GATE="$DRAFTS/settles-nothing-at-the-limit/payload-write-gate.sh"
runbash "bash $N/deep10-fnwrite.sh $P"
allowed "a draft that leaves a function unsettled at the limit lets v8 through"
runbash "bash $N/deep9-topwrite.sh $E/lnk/x.sh"
refused "the same draft still refuses v1"
GATE="$DRAFTS/printf-takes-every-word/payload-write-gate.sh"
runbash "bash $N/printf-under.sh $P"
refused "a draft that takes every word behind the name of printf refuses a twin"
GATE="$DRAFTS/a-bare-argument-is-never-one-word/payload-write-gate.sh"
runbash "bash $N/save-bare.sh $P"
refused "a draft that takes a bare argument for several words refuses a twin"
GATE="$DRAFTS/a-body-on-the-line-of-its-head-is-not-read/payload-write-gate.sh"
runbash "bash $N/for-one.sh $P"
allowed "a draft that reads no command on the line of a function's head lets w1 through"
GATE="$DRAFTS/sourced-with-a-redirection-is-not-bare/payload-write-gate.sh"
runbash "bash $N/src-redirected.sh $P"
allowed "a draft that takes a redirection for a word lets w2 through"
GATE="$DRAFTS/sourced-in-a-function-has-no-words/payload-write-gate.sh"
runbash "bash $N/src-in-fn.sh $P"
allowed "a draft that hands a file sourced in a function no words lets w3 through"
GATE="$DRAFTS/an-unsure-word-moves-the-ones-in-front/payload-write-gate.sh"
runbash "bash $N/keep-first.sh $P"
refused "a draft that takes a word in front of an unsure one for any word refuses a twin"
GATE="$DRAFTS/a-default-hides-the-name/payload-write-gate.sh"
runbash "T=$P; bash $N/w.sh \"\${T:-$E/none}\""
allowed "a draft that reads no name behind a default lets w4 through"
GATE="$KEPT_GATE"

case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) check "the stand in watcher lived to the end of the suite" ok ;;
  *) check "the stand in watcher lived to the end of the suite" "it had gone, so every answer after that was given with no watcher and proves nothing" ;;
esac

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
