#!/usr/bin/env bash
# Tests for check-zsh-words.sh and its judge zsh_words_gate.py (claude-config#5334): a Bash command
# that keeps several words in one variable and uses it unquoted, which zsh does not split, is
# refused before it runs, naming the form to write, and a command that is right as written passes.
#
# The forms, each measured with zsh 5.9 (the readings are in the judge's header):
#   G="git -C dir"; $G show            one word, so "command not found: git -C dir"
#   R="--repo a --reason b"; gh x $R   one argument, so "unknown flag"
#   F="a.ts b.ts"; wc -l $F            one argument, so "a.ts b.ts: No such file"
#   A=$(find ...); for d in $A         one pass through the loop, with every line as its one item
#
# The hook never runs the command, so nothing here does either: each case hands the hook a
# PreToolUse payload and reads its exit code and what it said. Every refused case is also run
# against a LOOSER copy of the judge whose table of rules is empty, and must pass there (L1): that
# proves the refusal comes from a rule, not from a reader that failed and refused everything.
#
# check-zsh-words-fixtures/ holds commands sessions really ran, with their names and paths made
# neutral: refused.jsonl, each with the rule that refuses it and the fix its refusal must name, and
# passed.jsonl, commands that ran right and must never be refused.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/check-zsh-words.sh"
JUDGE="$DIR/zsh_words_gate.py"
FIXTURES="$DIR/check-zsh-words-fixtures"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '${3:0:400}')"; fi; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }

command -v python3 >/dev/null 2>&1 || { echo "test-check-zsh-words: python3 is not on PATH, so nothing was verified." >&2; exit 2; }

# The looser copy: the hook, its judge and its libraries, with the judge's table of rules emptied.
LOOSE="$WORKDIR/loose"; mkdir -p "$LOOSE/lib"
cp "$HOOK" "$JUDGE" "$LOOSE/" 2>/dev/null || bad "#5334 $HOOK or $JUDGE does not exist, so there is no hook to copy"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$LOOSE/lib" push-scope.sh shell-words.py || bad "#5334 the hook helpers could not be installed into $LOOSE/lib"
# The table is emptied where it is written, and found to have been, since an edit that matched
# nothing would leave every looser run proving nothing (L100).
loosened="$(python3 - "$LOOSE/zsh_words_gate.py" <<'PY'
import sys
p = sys.argv[1]
try:
    s = open(p).read()
except OSError:
    s = ""
if s.count("\nRULES = (\n") != 1:
    print("missing")
else:
    open(p, "w").write(s.replace("\nRULES = (\n", "\nRULES = () and (\n", 1))
PY
)"
[ -z "$loosened" ] || bad "#5334 the line RULES = ( was not found once in the judge to empty, so the looser runs prove nothing"

payload(){ # payload <command>
  python3 -c 'import json, sys; print(json.dumps({"tool_name": "Bash", "tool_input": {"command": sys.argv[1]}, "cwd": sys.argv[2]}))' "$1" "$WORKDIR"
}
judge(){ # judge <command> [hook]: sets out and rc, as zsh runs the Bash tool on both Macs
  out="$(payload "$1" | SHELL=/bin/zsh bash "${2:-$HOOK}" 2>&1)"; rc=$?
}
refused(){ # refused <name> <command> <the fix the refusal must name>
  judge "$2"
  check_eq "#5334 refused: $1" "2" "$rc"
  check "#5334 and the refusal names the fix: $1" "$3" "$out"
  judge "$2" "$LOOSE/check-zsh-words.sh"
  check_eq "#5334 the looser copy, whose table of rules is empty, lets it through: $1" "0|" "$rc|$out"
}
allowed(){ # allowed <name> <command>
  judge "$2"
  check_eq "#5334 allowed: $1" "0|" "$rc|$out"
}
rule_of(){ # rule_of <command>: the name of the rule that refuses it, as the judge's --name mode says it
  payload "$1" | SHELL=/bin/zsh python3 "$JUDGE" --name 2>/dev/null
}

# 1. The fixture of commands sessions really ran and that failed: each is refused, by the rule its
# row names, and the refusal names the fix. A fixture that could not be read fails here rather than
# running no case (L98).
python3 - "$FIXTURES" "$WORKDIR/rows" <<'PY' || bad "#5334 the fixtures in $FIXTURES could not be read"
import json, os, sys
src, out = sys.argv[1:3]
for kind, keys in (("refused", ("rule", "name", "fix", "command")), ("passed", ("name", "command"))):
    os.makedirs(os.path.join(out, kind))
    rows = [json.loads(line) for line in open(os.path.join(src, kind + ".jsonl")) if line.strip()]
    for n, row in enumerate(rows):
        for key in keys:
            with open(os.path.join(out, kind, "%03d.%s" % (n, key)), "w") as f:
                f.write(row[key])
    with open(os.path.join(out, kind + ".count"), "w") as f:
        f.write(str(len(rows)))
PY
n_refused="$(cat "$WORKDIR/rows/refused.count" 2>/dev/null || echo 0)"
n_passed="$(cat "$WORKDIR/rows/passed.count" 2>/dev/null || echo 0)"
[ "$n_refused" -ge 16 ] && ok || bad "#5334 the fixture of real failing commands holds $n_refused rows, fewer than the 16 it was written with"
[ "$n_passed" -ge 29 ] && ok || bad "#5334 the fixture of real passing commands holds $n_passed rows, fewer than the 29 it was written with"
for f in "$WORKDIR"/rows/refused/*.command; do
  [ -e "$f" ] || continue
  b="${f%.command}"
  name="$(cat "$b.name")"; command="$(cat "$f")"
  refused "a real failing command, $name" "$command" "$(cat "$b.fix")"
  check_eq "#5334 and it is refused by the rule its row names: $name" "$(cat "$b.rule")" "$(rule_of "$command")"
done

# 2. The fixture of commands that ran right: none is refused.
for f in "$WORKDIR"/rows/passed/*.command; do
  [ -e "$f" ] || continue
  allowed "a real passing command, $(cat "${f%.command}.name")" "$(cat "$f")"
done

# 3. Every rule in the judge's table has a real failing command in the fixture, so a rule added to
# the table without one fails here.
rules="$(python3 "$JUDGE" --rules 2>/dev/null)"
[ -n "$rules" ] && ok || bad "#5334 the judge's --rules mode printed no rule"
while IFS= read -r rule; do
  [ -n "$rule" ] || continue
  if grep -q -x -F "$rule" "$WORKDIR"/rows/refused/*.rule 2>/dev/null; then ok; else bad "#5334 the rule \"$rule\" has no real failing command in $FIXTURES/refused.jsonl"; fi
done <<EOF
$rules
EOF

# 4. A command run from a variable holding several words.
refused "the name in braces" 'G="git -C /x/y"; ${G} status' '"${G[@]}"'
refused "a single quoted value" "G='git -C /x/y'; \$G status" '"${G[@]}"'
refused "behind command" 'G="git -C /x/y"; command $G status' '"${G[@]}"'
refused "behind noglob" 'G="git -C /x/y"; noglob $G status' '"${G[@]}"'
refused "behind time" 'G="git -C /x/y"; time $G status' '"${G[@]}"'
refused "inside if" 'G="git -C /x/y"; if $G diff --quiet; then echo same; fi' '"${G[@]}"'
refused "in a subshell" 'G="git -C /x/y"; ( $G status )' '"${G[@]}"'
refused "#5132 set and run in a subshell behind a closing word, which zsh runs" 'if true; { true } ( G="git -C /x/y"; $G status )' '"${G[@]}"'
allowed "#5132 control: set and only printed in such a subshell" 'if true; { true } ( G="git -C /x/y"; echo $G )'
refused "set with export" 'export G="git -C /x/y"; $G status' '"${G[@]}"'
refused "set with local in a function" 'f() { local G="git -C /x/y"; $G status; }; f' '"${G[@]}"'
refused "in zsh -c" "zsh -c 'G=\"git -C /x/y\"; \$G status'" '"${G[@]}"'
refused "the refusal writes the array out" 'G="git -C /x/y"; $G status' 'G=(git -C /x/y)'
judge 'G="git -C /x/y"; $G status | wc -l'
check "#5334 the refusal says what zsh does" "does not split" "$out"
check "#5334 and what the failure looks like" "command not found" "$out"
check "#5334 and names the variable" '$G' "$out"
allowed "one word in the variable" 'G=git; $G status'
allowed "one word in quotes" 'G="git"; $G status'
allowed "an array, run quoted" 'G=(git -C /x/y); "${G[@]}" status'
allowed "split on purpose with =" 'G="git -C /x/y"; ${=G} status'
allowed "split on purpose with the short form" 'G="git -C /x/y"; $=G status'
allowed "handed to eval, which reads the words again" 'G="git -C /x/y"; eval $G status'
allowed "shwordsplit turned on" 'setopt shwordsplit; G="git -C /x/y"; $G status'
allowed "SH_WORD_SPLIT turned on" 'setopt SH_WORD_SPLIT; G="git -C /x/y"; $G status'
allowed "emulate sh" 'emulate sh; G="git -C /x/y"; $G status'
allowed "set again to one word before it is run" 'G="git -C /x/y"; G=git; $G status'
allowed "read into before it is run" 'G="git -C /x/y"; read -r G < f.txt; $G status'
allowed "a loop's own name" 'G="git -C /x/y"; for G in ls pwd; do $G; done'
# A path with a space in it is one word to zsh, and zsh runs it (measured): refusing it would
# refuse a command that works.
allowed "a program whose path holds a space" 'APP="/Applications/Some App.app/Contents/MacOS/Some App"; $APP --version'
allowed "a relative program path that starts with a spaced folder" 'T="My Tools/run.sh"; $T'
allowed "quoted where it is run, which fails the same way in every shell" 'G="git -C /x/y"; "$G" status'
allowed "bash -c, where the variable is split" "bash -c 'G=\"git -C /x/y\"; \$G status'"
allowed "sh -c" "sh -c 'G=\"git -C /x/y\"; \$G status'"
allowed "the variable is never run" 'G="git -C /x/y"; echo "$G status"'

# What a variable was set to is kept only as far as zsh keeps it (each measured with zsh 5.9): a
# function's local ends with the function, a subshell's and a substitution's assignments end with
# them, and one written in front of a command lasts for that command alone.
allowed "a function's local ends with the function" 'G=git; f() { local G="echo hello world"; print -r -- $G; }; f; $G status'
allowed "a function's local, the brace against the name" 'G=git; f(){ local G="echo hello world"; print -r -- $G; }; f; $G status'
allowed "a function's local, written with the word function" 'G=git; function f { local G="echo hello world"; print -r -- $G; }; f; $G status'
allowed "a function's local, the body on lines of its own" $'G=git\nf()\n{\n  local G="echo hello world"\n  print -r -- $G\n}\nf\n$G status'
allowed "a name a function may have set again is not judged after it" 'G="git -C /x/y"; fix() { G=git; }; fix; $G status'
allowed "a subshell's assignment ends with the subshell" 'G=git; (G="echo a b"; print $G); $G status'
allowed "a substitution's assignment ends with the substitution" 'G=git; x=$(G="echo a b"; print $G); $G status'
allowed "a subshell's assignment in zsh -c ends with the subshell" "zsh -c 'G=git; (G=\"echo a b\"; print \$G); \$G status'"
# A script handed to zsh by a heredoc or a pipe reaches the judge as commands without their text,
# so which of them a subshell ran is not known: a name set twice there is not judged.
allowed "a subshell's assignment in a script handed to zsh by a heredoc" $'zsh <<\'EOF\'\nG=git; (G="echo a b"; print $G); $G status\nEOF'
allowed "a subshell's assignment in a script handed to zsh by a pipe" "echo 'G=git; (G=\"echo a b\"; print \$G); \$G status' | zsh"
refused "control: set once and run in a subshell, in a script handed to zsh by a heredoc" $'zsh <<\'EOF\'\nG="git -C /x/y"\n(cd /x; $G status)\nEOF' '"${G[@]}"'
refused "control: set twice and run, in a script handed to zsh by a heredoc that holds no subshell" $'zsh <<\'EOF\'\nG=git\nG="git -C /x/y"\n$G status\nEOF' '"${G[@]}"'
allowed "set in front of a command, for that command alone" 'G=git; G="git -C /x/y" ./run.sh; $G status'
allowed "stored again by printf -v" 'G="git -C /x/y"; printf -v G %s git; $G status'
allowed "an array assignment runs nothing" 'G="git -C /x/y"; ARGS=( $G more ); print -l $ARGS'
allowed "an array assignment over several lines runs nothing" $'G="git -C /x/y"\nARGS=(\n  $G\n  more\n)\nprint -l $ARGS'
allowed "a word of an array that reads like an assignment sets nothing" 'G=git; ENVS=( G="git -C /x/y" H=1 ); $G status'
refused "set by local and run in the same function, the brace against the name" 'f(){ local G="git -C /x/y"; $G status; }; f' '"${G[@]}"'
refused "set in a function without local and run in it" 'f() { G="git -C /x/y"; $G status; }; f' '"${G[@]}"'
refused "set and run in one subshell" '( G="git -C /x/y"; $G status )' '"${G[@]}"'
refused "set and run in one substitution" 'x=$(G="git -C /x/y"; $G status)' '"${G[@]}"'
refused "run after a function that has a local of another name" 'G="git -C /x/y"; f() { local H=1; echo $H; }; f; $G status' '"${G[@]}"'
refused "run after a function whose local has the same name" 'G="git -C /x/y"; f() { local G=ls; $G; }; f; $G status' '"${G[@]}"'
refused "run after a subshell that leaves it alone" 'G="git -C /x/y"; (cd /x; ls); $G status' '"${G[@]}"'
refused "run after a subshell that set it again" 'G="git -C /x/y"; (G=git; $G status); $G status' '"${G[@]}"'
refused "run after a command with another name set in front" 'G="git -C /x/y"; LANG=C sort f.txt; $G status' '"${G[@]}"'
refused "run after an array assignment" 'G="git -C /x/y"; A=(a b); $G status' '"${G[@]}"'

# 5. Flags, or file names, kept in one string and handed over as one argument.
refused "two short flags" 'O="-n -e"; grep $O pattern file.txt' '"${O[@]}"'
refused "a long flag and its value" 'R="--repo acme/shop"; gh issue list $R' '"${R[@]}"'
refused "a short flag with a value, then another flag" 'P="-U postgres -h localhost"; psql $P -c "select 1"' '"${P[@]}"'
refused "the flags in braces" 'R="--repo acme/shop --state open"; gh issue list ${R}' '"${R[@]}"'
refused "two files for wc" 'F="src/a.ts src/b.ts"; wc -l $F' '"${F[@]}"'
judge 'R="--repo acme/shop --state open"; gh issue list $R'
check "#5334 the flags refusal says what the command is given" "one argument" "$out"
check "#5334 and writes the array out" "R=(--repo acme/shop --state open)" "$out"
# One short flag and its value in one word is read by getopt as the flag and its value (measured:
# N="-n 2"; head $N prints two lines), so it works and passes.
allowed "one short flag and its value" 'N="-n 5"; head $N file.txt'
allowed "one short flag and a sentence" 'M="-m two words"; git commit $M'
allowed "flags printed" 'R="--repo acme/shop --state open"; echo $R'
allowed "flags tested" 'R="--repo acme/shop --state open"; [ -n $R ] && echo set'
allowed "flags copied to another variable" 'R="--repo acme/shop --state open"; X=$R'
allowed "flags handed to eval" 'R="--repo acme/shop --state open"; eval gh issue list $R'
allowed "flags quoted, which every shell hands over as one argument" 'R="--repo acme/shop --state open"; gh issue list "$R"'
allowed "a sentence as one argument, which is what is meant" 'MSG="fix the bug"; git commit -m $MSG'
allowed "a query as one argument" 'Q="select 1"; psql -c $Q'
allowed "a folder with a space in its name" 'D="/opt/dev/My Docs"; ls $D'
allowed "a folder with a space, every part like a file" 'D="/opt/dev/My.app Support/x.txt"; ls $D'
allowed "file names as an option's value" 'T="index.ts utils.ts"; gh pr create --title $T'
allowed "one file" 'F="src/a.ts"; wc -l $F'
allowed "a sentence that names files" 'F="notes on a.ts b.ts"; wc -c $F'
allowed "versions, not files" 'V="1.2 1.3"; tool check $V'

# A variable standing where the command reads one value is that value, whatever it holds (each
# measured with zsh 5.9): an option's value, a here string, a redirection's target, a search
# pattern. After -- no word is read as flags; file names there are still file names.
allowed "a message that starts like a flag, after -m" 'MSG="--amend is refused here"; git commit -m $MSG'
allowed "a message after -am" 'MSG="--amend is refused here"; git commit -am $MSG'
allowed "a title that starts like a flag, after --title" 'T="--force flags are refused"; gh issue create --title $T --body x'
allowed "a pattern that starts like a flag, after --" 'PAT="--repo a/b"; grep -rn -- $PAT .'
allowed "a pattern that starts like a flag, after -e" 'PAT="--repo a/b"; grep -rn -e $PAT .'
allowed "a pattern that starts like a flag, after -rne" 'PAT="--repo a/b"; grep -rne $PAT .'
allowed "flags as a here string" 'ARGS="--foo --bar"; wc -w <<< $ARGS'
allowed "a redirection's target that starts like a flag" 'OUT="--weird name"; echo hi > $OUT'
allowed "the value of jq --arg" "O=\"--watch --coverage\"; jq -n --arg o \$O '\$o'"
allowed "flags handed to ssh, which joins its words for the far shell to split" 'F="--all --oneline"; ssh host git log $F'
allowed "a rule of dashes, which is no flag" 'HR="---- done ----"; say $HR'
allowed "a message of file names after -qm" 'Q="a.md b.md"; git commit -qm $Q'
allowed "file names as a here string" "F=\"a.ts b.ts\"; tr ' ' '\\n' <<< \$F"
allowed "a dotted search pattern, the first word rg reads" 'Q="console.log error.stack"; rg -n $Q src'
allowed "a dotted search pattern for grep" 'Q="console.log error.stack"; grep -rn $Q src'
allowed "one element of an array" 'T="a.md b.md"; TITLES=(first $T third); print -l $TITLES'
refused "flags after the word a long option takes" 'R="--repo acme/shop --state open"; gh issue list --limit 5 $R' '"${R[@]}"'
refused "flags after a word that follows --" 'A="--area lanes --fast"; python3 run.py start 7 -- queue watch $A' '"${A[@]}"'
refused "flags for git log, not through ssh" 'F="--all --oneline"; git log $F' '"${F[@]}"'
refused "flags in front of a redirection" 'R="--repo acme/shop --state open"; gh issue list $R > out.txt' '"${R[@]}"'
refused "file names after --" 'F="src/a.ts src/b.ts"; git log --oneline -- $F' '"${F[@]}"'
refused "file names for grep, after its pattern" 'F="src/a.ts src/b.ts"; grep -n word $F' '"${F[@]}"'
refused "file names in front of a redirection" 'F="src/a.ts src/b.ts"; wc -l $F > out.txt' '"${F[@]}"'
allowed "a dotted search pattern of longer words" 'Q="console.log error.message"; rg -n $Q src'
allowed "a pattern of file names for grep -F, the first word it reads" 'Q="settings.json hooks.json"; grep -c -F $Q README.md'
allowed "file names as a pattern for find -name" 'P="x.ts y.ts"; find . -name $P'
allowed "file names as the value of -m, for a command with no row in the table" 'T="index.ts utils.ts"; sometool -m $T'
# A single letter option takes a value only for the commands it takes one for (each failure
# measured with zsh 5.9): wc -c, ls -t and grep -c take none, so what follows them is judged.
refused "file names after wc -c, which takes no value" 'F="src/a.ts src/b.ts"; wc -c $F' '"${F[@]}"'
refused "file names after ls -t, which takes no value" 'F="src/a.ts src/b.ts"; ls -t $F' '"${F[@]}"'
refused "file names after ls -lt" 'F="src/a.ts src/b.ts"; ls -lt $F' '"${F[@]}"'
refused "flags after grep -c, which takes no value" 'O="-n -i"; grep -c $O one a.ts' '"${O[@]}"'
refused "file names after git diff -w, which takes no value" 'F="src/a.ts src/b.ts"; git diff -w $F' '"${F[@]}"'
refused "flags for ssh itself, in front of the host" 'O="-p 22 -i key"; ssh $O host ls' '"${O[@]}"'
allowed "flags for the far command, after ssh's own options and the host" 'F="--all --oneline"; ssh -p 22 host git log $F'
allowed "file names for the far command, after ssh's host" 'F="src/a.ts src/b.ts"; ssh -i key user@host wc -l $F'
refused "flags for ssh itself, after one of its own options" 'O="-v -q"; ssh -p 22 $O host ls' '"${O[@]}"'
refused "file names after -q, for a command with no row in the table" 'T="index.ts utils.ts"; sometool -q $T' '"${T[@]}"'
refused "file names after find -print, which takes no value" 'F="src/a.ts src/b.ts"; find . -print $F' '"${F[@]}"'
refused "file names after git add -v, which takes no value" 'F="src/a.ts src/b.ts"; git add -v $F' '"${F[@]}"'
refused "file names after wc -c, the command named by its path" 'F="src/a.ts src/b.ts"; /usr/bin/wc -c $F' '"${F[@]}"'
# A name in quotes whole runs the same command (measured with zsh 5.9: "wc", "export", "command",
# "noglob" and "read" each run as the bare word does), and the reader leaves such a word as typed.
refused "file names after wc -c, the name in double quotes" 'F="src/a.ts src/b.ts"; "wc" -c $F' '"${F[@]}"'
refused "file names after wc -c, the name in single quotes" "F=\"src/a.ts src/b.ts\"; 'wc' -c \$F" '"${F[@]}"'
refused "file names after wc -c, the path in quotes" 'F="src/a.ts src/b.ts"; "/usr/bin/wc" -c $F' '"${F[@]}"'
refused "file names after ls -t, the name in quotes" 'F="src/a.ts src/b.ts"; "ls" -t $F' '"${F[@]}"'
refused "file names after wc -c, behind command in quotes" 'F="src/a.ts src/b.ts"; "command" wc -c $F' '"${F[@]}"'
refused "a command run from a variable, behind noglob in quotes" 'G="git -C /x/y"; "noglob" $G status' '"${G[@]}"'
refused "set with export in quotes" '"export" G="git -C /x/y"; $G status' '"${G[@]}"'
allowed "file names for echo, the name in quotes" 'F="src/a.ts src/b.ts"; "echo" $F'
allowed "file names for printf, the name in single quotes" "F=\"src/a.ts src/b.ts\"; 'printf' \$F"
allowed "file names as a pattern for grep, the name in quotes" 'P="a.ts b.ts"; "grep" $P notes.txt'
allowed "file names for the far command, ssh in quotes" 'F="src/a.ts src/b.ts"; "ssh" host wc -l $F'
allowed "file names as a pattern for find -name, find in quotes" 'P="x.ts y.ts"; "find" . -name $P'
allowed "a variable read sets again, read in quotes" 'G="git -C /x/y"; echo ls | { "read" G; $G; }'
# A reserved word in quotes is no reserved word: zsh looks for a program named for.
check_eq "a loop word in quotes is not read as a loop" "file names kept in one string" "$(rule_of 'F="a.ts b.ts"; "for" f in $F; do echo x; done')"
allowed "a message after a run of options that ends in -m" 'MSG="a.ts b.ts"; git commit -am $MSG'
allowed "a count after head -n" 'N="a.ts b.ts"; head -n $N'
# The table is by command, so an option another subcommand reads a value after passes for all of
# them: git diff -b takes none, and git checkout -b takes one.
allowed "a stated miss: file names after git diff -b" 'F="src/a.ts src/b.ts"; git diff -b $F'
allowed "a stated miss: flags right after a long option" 'R="--repo a/b --reason x"; gh pr list --draft $R'
allowed "a stated miss: a name a function sets without local, used after it" 'f() { G="git -C dir"; }; f; $G show'
refused "file names after a bare --, for cat" 'F="src/a.ts src/b.ts"; cat -- $F' '"${F[@]}"'

# 6. A loop over a list kept in one string, or over the lines a substitution printed.
refused "words written out in a string" 'L="a b c"; for x in $L; do echo "$x"; done' '${=L}'
# scanners-before-push.sh takes a suite whose code names git's command that lists every tracked
# file for a whole tree scanner, and this suite reads no tree, so the list here comes from a diff.
refused "a substitution in quotes" 'A="$(git diff --name-only)"; for f in $A; do wc -l "$f"; done' '${(f)A}'
refused "backquotes" 'A=`ls`; for f in $A; do echo "$f"; done' '${(f)A}'
refused "among other words" 'A=$(ls src); for f in README.md $A; do echo "$f"; done' '${(f)A}'
refused "select" 'A=$(ls src); select f in $A; do echo "$f"; break; done' '${(f)A}'
judge 'A=$(ls src); for f in $A; do echo "$f"; done'
check "#5334 the loop refusal says the loop runs once" "runs once" "$out"
allowed "a substitution written in the loop, which zsh splits" 'for f in $(ls src); do echo "$f"; done'
allowed "one value by construction, head -1" 'A=$(ls -t | head -1); for f in $A; do echo "$f"; done'
allowed "one value by construction, rev-parse" 'A=$(git rev-parse HEAD); for c in $A HEAD~1; do git show -s $c; done'
allowed "an array" 'A=($(ls src)); for f in $A; do echo "$f"; done'
allowed "split by line where it is read" 'A=$(ls src); for f in ${(f)A}; do echo "$f"; done'
allowed "split by word where it is read" 'L="a b c"; for x in ${=L}; do echo "$x"; done'
allowed "quoted, one pass in every shell" 'A=$(ls src); for f in "$A"; do echo "$f"; done'
allowed "words written in the loop" 'for x in a b c; do echo "$x"; done'
allowed "a loop in bash -c" "bash -c 'A=\$(ls src); for f in \$A; do echo \$f; done'"
allowed "one value by construction, the current branch" 'B=$(git branch --show-current); for b in $B main; do echo $b; done'
allowed "a list set in front of a command, for that command alone" 'L=git; L="a b c" ./run.sh; for x in $L; do echo $x; done'
allowed "a list set in front of a command that has a redirection" 'L=git; L="a b c" ./run.sh > out.txt 2>&1; for x in $L; do echo $x; done'
# A redirection after an assignment runs no command, so zsh keeps the assignment (measured).
refused "set from a substitution with its errors sent away" 'A=$(find . -name x) 2>/dev/null; for d in $A; do echo $d; done' '${(f)A}'
refused "set from a substitution, the redirection and its target two words" 'A=$(ls src) 2> /dev/null; for f in $A; do echo $f; done' '${(f)A}'
refused "set to a command with a redirection after it, then run" 'G="git -C /x/y" 2>/dev/null; $G status' '"${G[@]}"'
refused "set from a substitution with two redirections after it" 'A=$(ls src) 2> /dev/null > out.txt; for f in $A; do echo $f; done' '${(f)A}'
allowed "a list set in front of a redirection and then a command" 'L=git; L="a b c" 2>/dev/null ./run.sh; for x in $L; do echo $x; done'
# The text cannot tell a substitution that prints one line from one that prints many, so this is
# refused on the day it prints one too, and the form the refusal names is right on both days.
refused "a substitution that may print many lines, beside a written word" 'ID=$(jq -r .id rows.jsonl); for x in $ID other; do echo $x; done' '${(f)ID}'

# 7. Another shell, another tool.
out="$(payload 'G="git -C /x/y"; $G status' | SHELL=/bin/bash bash "$HOOK" 2>&1)"; rc=$?
check_eq "#5334 under bash, where a variable is split into words, it passes" "0|" "$rc|$out"
out="$(payload "zsh -c 'G=\"git -C /x/y\"; \$G status'" | SHELL=/bin/bash bash "$HOOK" 2>&1)"; rc=$?
check_eq "#5334 under bash, a command that starts zsh itself is still refused" "2" "$rc"
out="$(python3 -c 'import json; print(json.dumps({"tool_name": "Write", "tool_input": {"file_path": "/tmp/x", "content": "G=\"git -C /x/y\"; $G status"}}))' | SHELL=/bin/zsh bash "$HOOK" 2>&1)"; rc=$?
check_eq "#5334 a Write holding the same text is not judged" "0|" "$rc|$out"

# Built is not wired (L3): registered to see every Bash call before it runs, blocking on failure.
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"
wired="$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
print(sum(1 for m in d["hooks"].get("PreToolUse", []) if m.get("matcher") == "Bash"
          for h in m["hooks"] if h.get("command", "").endswith("/hooks/check-zsh-words.sh")
          and h.get("onFailure") == "block"))' "${SETTINGS:-/dev/null}")"
check_eq "#5334 registered once as a PreToolUse hook on Bash, blocking on failure" "1" "$wired"

# A command the shared reader could only cut crudely, or that hands a shell commands made as it
# runs, is not refused on that reading. The control is the same command without the part the
# reader cannot vouch for.
allowed "a quote that never closes, so the reader cuts crudely" 'G="git -C /x/y"; $G status; echo "never closed'
allowed "a shell handed commands made as the line runs" 'G="git -C /x/y"; $G status; cat cmds.txt | bash'
refused "control: the same command, read in full" 'G="git -C /x/y"; $G status; cat cmds.txt' '"${G[@]}"'

# The text of a heredoc is not a command of the call unless zsh is the one handed it: a script
# written to a file, an issue body that shows the mistake, a script for bash or python.
allowed "a heredoc that writes a bash script" $'cat > "$work/x.sh" <<\'EOF\'\n#!/bin/bash\nCMD="git -C dir"\n$CMD status\nEOF'
allowed "a heredoc that is an issue body showing the mistake" $'gh issue create --title t --body-file - <<\'EOF\'\nThe mistake: G="git -C dir"; $G show\nEOF'
allowed "a heredoc that is an issue body, the mistake on lines of its own" $'gh issue create --title t --body-file - <<\'EOF\'\nG="git -C dir"\n$G show\nEOF'
allowed "a heredoc with no quotes on its marker, printed by cat" $'G="git -C dir"\ncat <<EOF\n$G show\nEOF'
allowed "a heredoc handed to bash" $'bash <<\'EOF\'\nG="git -C dir"\n$G show\nEOF'
allowed "a heredoc handed to bash -s, with a loop" $'bash -s <<\'EOF\'\nL="a b c"\nfor x in $L; do echo $x; done\nEOF'
allowed "a heredoc handed to python" $'python3 - <<\'PY\'\nG="git -C dir"\nprint(G)\nPY\necho $HOME'
allowed "a heredoc that writes a message naming the flags form" $'cat > "$work/msg.txt" <<\'EOF\'\nRefuse R="--repo a/b --reason x"; gh issue close 5 $R\nEOF'
allowed "a heredoc that writes notes showing the loop" $'cat > "$work/notes.md" <<\'EOF\'\nA=$(find . -name x)\nfor d in $A; do echo $d; done\nEOF'
refused "control: the same script handed to zsh" $'zsh <<\'EOF\'\nG="git -C dir"\n$G show\nEOF' '"${G[@]}"'

# 8. With the reader missing the command cannot be read word by word. A command whose text runs a
# variable beside a quoted string of several words is refused as not judged; a command without that
# shape still passes.
LONE="$WORKDIR/lone"; mkdir -p "$LONE"
cp "$HOOK" "$JUDGE" "$LONE/" 2>/dev/null
judge 'G="git -C /x/y"; $G status' "$LONE/check-zsh-words.sh"
check_eq "#5334 with lib/shell-words.py missing, a variable run beside a string of several words is refused" "2" "$rc"
check "#5334 and says it could not be read word by word" "could not be read" "$out"
check "#5334 and names the missing file" "shell-words.py" "$out"
check "#5334 and still names the fix" '"${name[@]}"' "$out"
judge 'M="two words"; echo "$M"' "$LONE/check-zsh-words.sh"
check_eq "#5334 control: with the reader missing, a string of several words that is only printed passes in silence" "0|" "$rc|$out"
judge 'git status' "$LONE/check-zsh-words.sh"
check_eq "#5334 control: with the reader missing, a command reading no variable passes in silence" "0|" "$rc|$out"

# With no python3 at all the wrapper reads the text the same crude way.
NOPY="$WORKDIR/nopy"; mkdir -p "$NOPY"
for t in bash; do
  p="$(command -v "$t" 2>/dev/null)" && [ -x "$p" ] && ln -sf "$p" "$NOPY/$t"
done
nopy(){ out="$(payload "$1" | SHELL=/bin/zsh PATH="$NOPY" "$NOPY/bash" "$HOOK" 2>&1)"; rc=$?; }
nopy 'G="git -C /x/y"; $G status'
check_eq "#5334 with no python3, a variable run beside a string of several words is refused" "2" "$rc"
check "#5334 and says why it could not be read" "python3" "$out"
check "#5334 and still names the fix" '"${name[@]}"' "$out"
nopy 'M="two words"; echo "$M"'
check_eq "#5334 control: with no python3, a string of several words that is only printed passes in silence" "0|" "$rc|$out"
nopy 'ls -la'
check_eq "#5334 control: with no python3, a command reading no variable passes in silence" "0|" "$rc|$out"

# A payload nothing can parse, running a variable beside a string of several words, is refused.
out="$(printf '{"tool_name": "Bash", "tool_input": {"command": "G=\\"git -C /x/y\\"; $G status"' | SHELL=/bin/zsh bash "$HOOK" 2>&1)"; rc=$?
check_eq "#5334 an unparseable payload running a variable beside a string of several words is refused" "2" "$rc"
check "#5334 and says the payload could not be read" "could not read the hook payload" "$out"
out="$(printf '{"tool_name": "Bash", "tool_input": {"command": "M=\\"two words\\"; echo $M"' | SHELL=/bin/zsh bash "$HOOK" 2>&1)"; rc=$?
check_eq "#5334 control: an unparseable payload that only prints its string passes in silence" "0|" "$rc|$out"

# A payload that parses, with the tool's input as one JSON string: each quote of the command then
# has three backslashes in front, and the command is still refused.
as_string(){ # as_string <command>: sets out and rc
  out="$(python3 -c 'import json, sys; print(json.dumps({"tool_name": "Bash", "tool_input": json.dumps({"command": sys.argv[1]})}))' "$1" | SHELL=/bin/zsh bash "$HOOK" 2>&1)"; rc=$?
}
as_string 'G="git -C /x/y"; $G status'
check_eq "#5334 a payload whose input is one JSON string, running a variable beside a string of several words, is refused" "2" "$rc"
as_string 'M="two words"; echo "$M"'
check_eq "#5334 control: a payload whose input is one JSON string that only prints its string passes in silence" "0|" "$rc|$out"

# 9. A byte that is not UTF-8 stops bash's =~ matching under a UTF-8 locale (claude-config#1885),
# so matched in the session locale alone, the quick exit would read what follows one as absent.
. "$DIR/lib/test_bad_byte_locale.sh" || bad "#1885 lib/test_bad_byte_locale.sh is missing, so the cases with a byte that is not UTF-8 have no locale to run under"
BAD_BYTE_LOCALE="$(bad_byte_locale)"
bad_byte_measured regex "#1885 the quick exit past a byte that is not UTF-8" || true
BAD=$'\xff'
raw_payload(){ printf '{"tool_name":"Bash","tool_input":{"command":"%s"},"cwd":"%s"}' "$1" "$WORKDIR"; }
utf8_run(){ # utf8_run <command> [PATH]: sets out and rc
  out="$(raw_payload "$1" | SHELL=/bin/zsh LC_ALL="$BAD_BYTE_LOCALE" PATH="${2:-$PATH}" bash "$HOOK" 2>&1)"; rc=$?
}
utf8_run "echo $BAD; G='git -C /x/y'; \$G status"
check_eq "#1885 a byte that is not UTF-8 in front does not hide the command from the gate" "2" "$rc"
check "#1885 and the refusal names the fix" '"${G[@]}"' "$out"
utf8_run "echo $BAD; git status"
check_eq "#1885 control: a byte in front of a command reading no variable still passes in silence" "0|" "$rc|$out"
utf8_run "echo $BAD; G='git -C /x/y'; \$G status" "$NOPY"
check_eq "#1885 with no python3, the crude reading past the byte still refuses it" "2" "$rc"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
