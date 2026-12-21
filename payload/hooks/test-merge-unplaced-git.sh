#!/usr/bin/env bash
# Tests for a git command whose subcommand the reader cannot place (claude-config#5456): one
# that is not written as a plain word (a brace range, a substitution, a variable, a pattern), one
# behind a word in front of it that the shell fills in or an option of git's no reading knows, a
# plain word that is no command of git's own (an alias), words handed in by xargs, git's name in
# capitals, and a program whose name is in braces no reading works out. Each is refused by name,
# with or without the word push in its text, typed and in a script file, and by every merge gate.
#
# Run: bash ~/.claude/hooks/test-merge-unplaced-git.sh
#
# The reader is asked in the throwaway repositories of lib/merge-push-route-harness.sh, with
# python3 present, and every merge gate the hooks block registers is then handed one command of
# each kind as a hook payload. Nothing is merged or pushed.

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HOOK_DIR/lib/merge-push-route-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-push-route-harness.sh is missing, so there are no throwaway repositories and no reader to ask. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mpr_make_feat
mpr_gates

# Assembled, never written out, so this file is not itself read as a push on its way in.
P="pu""sh"
TO="origin HEAD:main"
UNPLACED_SAYS="so whether it pushes another branch onto the default branch cannot be read before the command runs"

# Refused by name: a merge to both questions, untold, in the sentence of a git command nothing
# places, which holds the words given.
unplaced() {  # $1 = command, $2 = words the sentence must hold, $3 = what
  if ! mt_is_pr_merge "$1" "$FEAT"; then fail "$3: mt_is_pr_merge read it as no merge: $1"; return; fi
  if ! mt_runs_merge "$1" "$FEAT"; then fail "$3: mt_runs_merge read it as no merge: $1"; return; fi
  if ! mt_api_merge_untold "$1"; then fail "$3: mt_api_merge_untold let it through as a merge it can name: $1"; return; fi
  if [ "$MT_API_ROUTE" != untold ]; then fail "$3: the route was [$MT_API_ROUTE], not untold: $1"; return; fi
  if ! holds "$MT_API_WHY" "$UNPLACED_SAYS"; then fail "$3: the sentence is not the one for a git command nothing places: $MT_API_WHY"; return; fi
  if holds "$MT_API_WHY" "$2"; then pass; else fail "$3: the sentence does not say [$2]: $MT_API_WHY"; fi
}
# The same for a command written to a script file and run by its path. Each row has a file of its
# own: an answer is kept for a command's text, and two rows with one file name would share it.
SCRIPTS=0
unplaced_script() {  # $1 = the script's text, $2 = words the sentence must hold, $3 = what
  SCRIPTS=$((SCRIPTS + 1))
  printf '%s\n' "$1" > "$FEAT/unplaced-$SCRIPTS.sh"
  unplaced "bash unplaced-$SCRIPTS.sh" "$2" "$3, in a script file"
  if holds "$MT_API_WHY" "unplaced-$SCRIPTS.sh"; then pass; else fail "$3, in a script file: the sentence does not name the file: $MT_API_WHY"; fi
  rm -f "$FEAT/unplaced-$SCRIPTS.sh"
}
# A script file another reading refuses, in that reading's own sentence, which names the file.
refused_script() {  # $1 = the script's text, $2 = words the sentence must hold, $3 = what
  SCRIPTS=$((SCRIPTS + 1))
  printf '%s\n' "$1" > "$FEAT/unplaced-$SCRIPTS.sh"
  refused_untold "bash unplaced-$SCRIPTS.sh" "$3, in a script file"
  if holds "$MT_API_WHY" "$2" && holds "$MT_API_WHY" "unplaced-$SCRIPTS.sh"; then pass
  else fail "$3, in a script file: the sentence does not say [$2] of the file: $MT_API_WHY"; fi
  rm -f "$FEAT/unplaced-$SCRIPTS.sh"
}
# Refused, in whichever sentence: a merge to both questions, untold.
refused_untold() {  # $1 = command, $2 = what
  if ! mt_is_pr_merge "$1" "$FEAT"; then fail "$2: mt_is_pr_merge read it as no merge: $1"; return; fi
  if ! mt_runs_merge "$1" "$FEAT"; then fail "$2: mt_runs_merge read it as no merge: $1"; return; fi
  if ! mt_api_merge_untold "$1"; then fail "$2: mt_api_merge_untold let it through as a merge it can name: $1"; return; fi
  if [ "$MT_API_ROUTE" = untold ]; then pass; else fail "$2: the route was [$MT_API_ROUTE], not untold: $1"; fi
}
still() {  # $1 = command, $2 = what ; no merge at all
  nomerge "$FEAT" "$1" "control: $2"
}
still_script() {  # $1 = the script's text, $2 = what
  SCRIPTS=$((SCRIPTS + 1))
  printf '%s\n' "$1" > "$FEAT/unplaced-$SCRIPTS.sh"
  nomerge "$FEAT" "bash unplaced-$SCRIPTS.sh" "control: $2, in a script file"
  rm -f "$FEAT/unplaced-$SCRIPTS.sh"
}

WORD="a subcommand that is not written as a plain word"
FRONT="a word in front of its subcommand that the shell fills in as it runs"
OPTION="an option in front of its subcommand that no reading knows"
ALIAS="which is no command of git's own"
XARGS="handed in by xargs"
CAPS="in capitals"
BRACES="a program whose name is written with braces"

echo "merge-unplaced-git: the issue's spellings, each refused by name (#5456)"

unplaced "git pus{h..h} $TO" "$WORD" "1: the subcommand written with a brace range"
unplaced "git -c alias.p=$P p $TO" "$ALIAS" "2: an alias set on the command line"
lands "$FEAT" "git --attr-source HEAD~0 $P $TO" "main" "3: a valued option the reader did not know, its value read as the subcommand"
unplaced "GIT $P $TO" "$CAPS" "4: git's name in capitals"
unplaced "{{git,},} $P $TO" "$BRACES" "5: git's name in nested braces"
unplaced "{{git,$P},origin,HEAD:main}" "$BRACES" "5: the whole command in nested braces"
unplaced "echo $P $TO | xargs git" "$XARGS" "6: a push whose words xargs hands in"
unplaced "git -C \$(echo .) pu\"s\"h $TO" "$FRONT" "7: a folder that is a bare substitution, the subcommand in pieces"
unplaced "git \$(echo $P) $TO" "$WORD" "8: the subcommand made by a substitution"

echo "merge-unplaced-git: the same class in other spellings (#5456)"

unplaced "git \$(printf 'pu%s' sh) $TO" "$WORD" "a substitution that holds no word push"
unplaced "git \$(echo pu)sh $TO" "$WORD" "a substitution that makes half the word"
unplaced "git \`echo $P\` $TO" "$WORD" "a backquote substitution"
unplaced "git \"\$(echo $P)\" $TO" "$WORD" "a quoted substitution"
unplaced "git \$SUB $TO" "$WORD" "a variable nothing sets"
unplaced "git pu?h $TO" "$WORD" "a pattern the shell matches against file names"
unplaced "git pu{s..s}h $TO" "$WORD" "a brace range inside the word"
unplaced "{g..g}it $P $TO" "$BRACES" "git's name in a brace range"
unplaced "{g..g}it pus{h..h} $TO" "$BRACES" "a name and a subcommand in brace ranges, with no word of git's or push's in the text"
unplaced "Git $P $TO" "$CAPS" "git's name with one capital"
unplaced "/usr/bin/GIT $P $TO" "$CAPS" "git's name in capitals, by its path"
unplaced "GIT status" "$CAPS" "git's name in capitals with a subcommand that only reads"
unplaced "env GIT $P $TO" "$CAPS" "git's name in capitals behind env"
unplaced "\"GIT\" $P $TO" "$CAPS" "git's name in capitals, in quotes"
unplaced "bash -c 'GIT $P $TO'" "$CAPS" "git's name in capitals in a string a shell is handed"
unplaced "rtk GIT $P $TO" "$CAPS" "git's name in capitals behind rtk"
unplaced "rtk git p $TO" "$ALIAS" "an alias behind rtk"
unplaced "git -c ALIAS.p=$P p $TO" "$ALIAS" "an alias set in capitals"
unplaced "A=$P git --config-env=alias.p=A p $TO" "$ALIAS" "an alias set from the environment"
unplaced "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.p GIT_CONFIG_VALUE_0=$P git p $TO" "$ALIAS" "an alias set by git's own variables"
unplaced "git p $TO" "$ALIAS" "an alias no word of the command sets"
unplaced "git --no-such-valued status $P $TO" "$OPTION" "an option no reading knows with a value that is a command of git's"
refused_untold "git --no-such-option $P $TO" "an option of git's no reading knows, in front of a push another reading refuses"
unplaced "git -C \$(echo . status) $P $TO" "$FRONT" "a bare substitution that holds a command of git's own"
unplaced "git -c x=\$(echo a) pu\"s\"h $TO" "$FRONT" "a setting whose value is a bare substitution"
unplaced "echo $P $TO | xargs git -C ." "$XARGS" "xargs behind git -C"
refused_untold "echo HEAD:main | xargs git $P origin" "a push whose refspec xargs hands in, which another reading refuses"
unplaced "printf '%s' '$P $TO' | xargs -n 3 git" "$XARGS" "xargs with an option of its own"
unplaced "set -- $P $TO; git \"\$@\"" "$WORD" "the shell's own arguments, set in the command"

echo "merge-unplaced-git: the shell's own arguments beside a function or a pair of parentheses (#5456)"

# "$@" is the words of a call only inside the braces of a function the command defines. A pair
# of parentheses anywhere else in the text, or a function that does not hold the git command,
# leaves the words the shell's own.
OWN="set -- $P; git \"\$@\" $TO"
unplaced "$OWN; echo \"()\"" "$WORD" "own arguments, with a pair of parentheses in another command's word"
unplaced "$OWN; echo \"( )\"" "$WORD" "own arguments, with a spaced pair of parentheses in another command's word"
unplaced "$OWN; echo function x" "$WORD" "own arguments, with the word function as an argument"
unplaced "$OWN # ()" "$WORD" "own arguments, with a pair of parentheses in a comment"
unplaced "a=(); $OWN" "$WORD" "own arguments, after an empty array"
unplaced "set -- $P; git \"\$@\" origin \"\$()\"HEAD:main" "$WORD" "own arguments, with an empty substitution"
unplaced "set -- $P; git \$1 $TO; echo \"()\"" "$WORD" "the first own argument, with a pair of parentheses in an echo"
unplaced "set -- p; git -c alias.p=$P \"\$@\" $TO; echo \"()\"" "$WORD" "own arguments behind an alias set on the command line, with a pair of parentheses in an echo"
unplaced "f() { :; }; $OWN" "$WORD" "own arguments, after a function that does not hold the git command"
unplaced "f() { :; }; set -- p; git -c alias.p=$P \"\$@\" $TO" "$WORD" "own arguments behind an alias, after a function that does not hold the git command"
unplaced "f() { git \"\$@\"; }; $OWN" "$WORD" "own arguments, after a function that runs git with the words of its call"
unplaced "function f { :; }; $OWN" "$WORD" "own arguments, after a function written with the word function"
unplaced "f() ( : ); $OWN" "$WORD" "own arguments, after a function whose body is a subshell"
unplaced "f() if true; then :; fi; $OWN" "$WORD" "own arguments, after a function whose body opens no brace"
unplaced "f() { :; } 2>/dev/null; $OWN" "$WORD" "own arguments, after a function closed with a redirection"
unplaced "f() { { :; }; }; $OWN" "$WORD" "own arguments, after a function that holds a group"
unplaced "f() { case x in a) :;; esac; }; $OWN" "$WORD" "own arguments, after a function that holds a case"
unplaced "{ $OWN; }" "$WORD" "own arguments in a group that is no function's"
unplaced "echo 'f() { git \"\$@\"; }'; $OWN" "$WORD" "own arguments, after a function written inside a quoted word"
unplaced $'f() {\n  git "$@"\n}\nf status\nset -- '"$P"$'\ngit "$@" '"$TO" "$WORD" "own arguments on a line after a function written over lines"
unplaced $'set -- '"$P"$'\ngit "$@" '"$TO"$'\nf() {\n  git "$@"\n}' "$WORD" "own arguments on a line before a function written over lines"
# Inside the braces, a body that gives itself other arguments does not run the words of its call.
unplaced "f() { set -- $P; git \"\$@\" $TO; }; f" "$WORD" "a function that sets its own arguments"
unplaced "f() { set $P; git \"\$@\" $TO; }; f" "$WORD" "a function that sets its own arguments with no double dash"
unplaced "f() { builtin set -- $P; git \"\$@\" $TO; }; f" "$WORD" "a function that sets its own arguments behind builtin"
unplaced "f() { eval 'set -- $P'; git \"\$@\" $TO; }; f" "$WORD" "a function that runs an eval, which may set its arguments"
unplaced $'f() {\n  set -- '"$P"$'\n  git "$@" '"$TO"$'\n}\nf' "$WORD" "a function over lines that sets its own arguments"
# A body the function scan does not bound is placed nowhere, so git with own arguments in it
# is refused whatever the call hands it.
unplaced "f() ( git \"\$@\" ); f status" "$WORD" "a function whose body is a subshell"
unplaced "f() if true; then git \"\$@\"; fi; f status" "$WORD" "a function whose body opens no brace"
# The construct the rule stands down for: the words of a call, read where the call is.
still "f() { git \"\$@\"; }; f status" "a function that runs git with the words of its call"
still "f() { git \"\$@\"; }" "a function that runs git with the words of its call, not called"
still $'f() {\n  git "$@"\n}\nf status' "a function over lines that runs git with the words of its call"
still "function f { git \"\$@\"; }; f status" "a function written with the word function"
still "f() { { git \"\$@\"; }; }; f status" "git with the words of the call, in a group inside the function"
still "f() { g() { git \"\$@\"; }; g \"\$@\"; }; f status" "git with the words of the call, in a function inside the function"
still "f() { :; }; g() { git \"\$@\"; }; g status" "the second of two functions"
still "f() { git \"\$1\"; }; f status" "a function that runs git with the first word of its call"
still "f() { set -e; git \"\$@\"; }; f status" "a function that sets an option of the shell"
still "f() { set -euo pipefail; git \"\$@\"; }; f status" "a function that sets options of the shell, one with a name"
still "f() { local d=\"\$1\"; shift; git -C \"\$d\" \"\$@\"; }; f . status" "a function that shifts its arguments"
refused_untold "f() { git \"\$@\"; }; f $P $TO" "a call that hands a function the words of a push, which the reading of calls refuses"

echo "merge-unplaced-git: in a script file (#5456)"

refused_script "git pus{h..h} $TO" "a subcommand of git written with a brace" "a brace range"
unplaced_script "git -c alias.p=$P p $TO" "$ALIAS" "an alias set on the command line"
printf '%s\n' "git --attr-source HEAD~0 $P $TO" > "$FEAT/attr-source.sh"
in_script "$FEAT" "bash attr-source.sh" "main" "a valued option the reader did not know"
rm -f "$FEAT/attr-source.sh"
unplaced_script "GIT $P $TO" "$CAPS" "git's name in capitals"
unplaced_script "{{git,},} $P $TO" "$BRACES" "git's name in nested braces"
unplaced_script "echo $P $TO | xargs git" "$XARGS" "a push whose words xargs hands in"
unplaced_script "git -C \$(echo .) pu\"s\"h $TO" "$FRONT" "a folder that is a bare substitution"
unplaced_script "git \$(echo $P) $TO" "$WORD" "the subcommand made by a substitution"
unplaced_script "git \$(printf 'pu%s' sh) $TO" "$WORD" "a substitution that holds no word push"
unplaced_script "git p $TO" "$ALIAS" "an alias no word of the script sets"

echo "merge-unplaced-git: each sentence says how to write the command (#5456)"

# The words that tell the reader of a refusal what to change, one for each cause.
unplaced "git \$SUB status" "Write the subcommand as the plain word it is" "a subcommand that is a variable says to write it plain"
unplaced "git -C \$(pwd) status" "Put the substitution in double quotes" "a bare substitution in front says to quote it"
unplaced "git --no-such-option status" "with no such option in front of its subcommand" "an option no reading knows says to leave it out"
unplaced "git lfs pull" "is run by its own name in its place, as git-lfs" "a program git runs under another name says to run it by its own"
unplaced "seq 3 | xargs git" "with its words on the command itself" "words handed in by xargs says to write them on the command"
unplaced "GIT status" "in small letters" "git's name in capitals says to write it small"
unplaced "{g..g}it status" "Write the program's name out" "a name in braces says to write it out"
# What each sentence tells the reader to write is itself read as placed.
still "git -C \"\$(pwd)\" status" "the quoted substitution the sentence names"
still "git-lfs pull" "a program run by its own name"

echo "merge-unplaced-git: with no python3 (#5456)"

# The crude reading has no reader to ask. A brace range in a git command was no pair of braces
# to it, so the command was read as plain text that holds no push.
mpr_make_nopy
if PATH="$NOPY" "$NOPY/bash" -c 'command -v python3 >/dev/null 2>&1'; then
  fail "the folder of tools with no python3 still finds one, so no row below is read without it"
else
  for x in "git pus{h..h} $TO" "git pu{s..s}h $TO" "{g..g}it $P $TO" "git $P origin HEAD:ma{i..i}n"; do
    out="$(nopy_answer "$FEAT" "$x")"
    case "$out" in untold*) pass ;; *) fail "with no python3 a brace range is read as no push: $x: $out" ;; esac
  done
  for x in "git status" "git $P origin feature" "git log --oneline -3"; do
    out="$(nopy_answer "$FEAT" "$x")"
    if [ "$out" = passed ]; then pass; else fail "control: with no python3 a plain command is refused: $x: $out"; fi
  done
fi

echo "merge-unplaced-git: what another reading already refuses stays refused (#5456)"

# The issue's comment: the program's name wholly in quotes. Read since #5432 as words handed to npm.
refused_untold "\"npm\" run merge" "npm wholly in double quotes"
refused_untold "'npm' run merge" "npm wholly in single quotes"
refused_untold "git $P $TO" "a push to the default branch, written plain"
refused_untold "git {{$P,},} $TO" "a subcommand in nested braces"
refused_untold "git -C \"\$(cd . && pwd)\" pu\"s\"h $TO" "a folder that is a quoted substitution, the subcommand in pieces"
refused_untold "git --attr-source=HEAD~0 $P $TO" "a valued option with its value glued on"
refused_untold "g() { git \"\$@\"; }; g $P $TO" "the word push handed to a function that gives its words to git"

echo "merge-unplaced-git: git commands that are placed are left alone (#5456)"

still "git status" "git status"
still "git $P origin feature" "a push of the branch itself"
still "git -C . $P origin feature" "a push of the branch itself behind -C"
still "git --no-pager log --oneline -5" "an option of git's that takes no value"
still "git -c core.quotepath=false status --short" "a setting written out"
still "git -C \"\$(pwd)\" status" "a folder that is a quoted substitution"
still "git -C \"\$HOME/x\" log -1" "a folder that begins with a variable"
still "git -C \$REPO diff --stat" "a folder that is a bare variable"
still "git --git-dir=.git --work-tree=. status" "options with their values glued on"
still "git --attr-source HEAD~0 status" "a valued option the reader now knows"
# The files come from a diff, never from git's listing of the repository: the push gate takes a
# suite whose code names that listing for a whole tree scanner and runs it before every push.
still "git diff --name-only | xargs git add" "xargs in front of a subcommand written out"
still "git diff --name-only | xargs git checkout --" "xargs in front of a checkout"
still "git log --format='%h %s' -3 | cat" "a quoted format"
still "git show HEAD~{0..2}" "a brace range behind a subcommand that only reads"
still "git --version" "no subcommand at all"
# A pair of braces the reader writes out is judged by the command it makes.
still "git a{dd,dd} -A" "an add a pair of braces makes"
still "git {status,-s}" "a status a pair of braces makes"
still "git {add,commit} -A" "an add whose pair names a file"
refused_untold "git pu{sh,sh} $TO" "a push to the default branch a pair of braces makes"
unplaced "git {p,p} $TO" "$ALIAS" "an alias a pair of braces makes"
unplaced "git pu{s,s}{h,h} $TO" "$WORD" "two pairs in one word, which no reading writes out"
still "g() { git \"\$@\"; }; g status" "a function that gives its words to git, handed status"
still "echo git \$(date)" "git as a word echo prints"
still "ls .git/hooks" "a path that holds the letters"
still "for i in {1..3}; do echo \$i; done" "a brace range in a loop"
still_script "g() { git \"\$@\"; }"$'\n'"g status" "a function that gives its words to git, handed status"
still_script "G() { git -C \"\$R\" \"\${@:2}\"; }"$'\n'"G x log" "a helper that hands git all but its first word"
still_script "git status"$'\n'"git -C \"\$(pwd)\" log -1" "placed git commands"

echo "merge-unplaced-git: the reader's own answers (#5456)"

# The code stands where a gh command's action does, which git has none of.
code_of() {  # $1 = one command ; prints the reader's code for its git subcommand
  local f
  f="$(printf '%s' "$1" | python3 "$HOOK_DIR/lib/shell-words.py" tool)" || { printf 'failed'; return; }
  f="${f#*$'\x1d'}"; f="${f#*$'\x1d'}"; printf '%s' "${f%%$'\x1d'*}"
}
code() {  # $1 = command, $2 = the code expected, $3 = what
  local got; got="$(code_of "$1")"
  if [ "$got" = "$2" ]; then pass; else fail "the reader's code for $3 is [$got], not [$2]: $1"; fi
}
code "git status" "" "a subcommand written out"
code "git $P $TO" "" "a push written out"
code "git pu\"s\"h $TO" "" "a push in quoted pieces, which the reader writes plain"
code "git pus{h..h} $TO" "word" "a brace range"
code "git \"\$@\"" "own" "the arguments of the function it stands in"
code "git -C \"\$1\" \"\${@:2}\"" "own" "the arguments behind a folder"
code "git \$1 origin" "own" "one argument"
code "git \$x origin" "word" "a variable"
code "git p $TO" "alias" "a plain word that is no command of git's own"
code "git --attr-source x status" "" "a valued option with its value"
code "git --no-such-option status" "option" "an option no reading knows"
code "git -C \$(pwd) status" "front" "a bare substitution in front"
code "git -C \"\$(pwd)\" status" "" "a quoted substitution in front"
code "xargs git" "xargs" "no subcommand behind xargs"
code "xargs git $P origin" "xargs" "a push behind xargs"
code "xargs git add" "" "an add behind xargs"
code "git --version" "" "no subcommand"
# Git's name in capitals is the reader's to mark, in a field of its own, so no gate compares a
# word with git's name by hand: the field names the program as typed, behind a runner too.
field() {  # $1 = command, $2 = the field's tool and name expected, $3 = what
  local got
  got="$(printf '%s' "$1" | python3 "$HOOK_DIR/lib/shell-words.py" tool | tr '\035' '|')" || got=failed
  if [ "$got" = "$2" ]; then pass; else fail "the reader's field for $3 is [$got], not [$2]: $1"; fi
}
field "GIT $P $TO" "capitals|GIT||" "git's name in capitals"
field "/usr/bin/Git status" "capitals|Git||" "git's name with one capital, by its path"
field "rtk GIT $P $TO" "capitals|GIT||" "git's name in capitals behind rtk"
field "env A=1 \"G\"IT status" "capitals|GIT||" "git's name in capitals, quoted in part, behind env"
field "echo GIT" "" "the word in capitals as an argument"
field "rtk init" "rtk|init||" "a subcommand of rtk's own"
field "gitk --all" "" "another program whose name begins as git's does"

# The list of git's own commands has a second home, in the design round guard, which reads the
# same question. A name that guard holds and the reader does not would be refused here as an
# alias while that guard reads it as git's own.
RULES="$HOOK_DIR/../mods/design-round-guard/hooks/rules.ts"
if [ -f "$RULES" ]; then
  # The program is read outside the substitution: bash 3.2 misreads a heredoc holding a quote
  # inside one.
  IFS= read -r -d '' prog <<'PY' || true
import importlib.util, re, sys
text = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"GIT_OWN_COMMANDS[^=]*=\s*new Set\(\s*\(\s*'([^']*)'", text)
theirs = set(m.group(1).split()) if m else set()
spec = importlib.util.spec_from_file_location("sw", sys.argv[2])
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)
if not theirs:
    print("the guard's list was not found")
else:
    print(" ".join(sorted(theirs - set(getattr(sw, "GIT_OWN_COMMANDS", ())))) or "none")
PY
  missing="$(python3 -B -c "$prog" "$RULES" "$HOOK_DIR/lib/shell-words.py" </dev/null)"
  # A program that printed nothing compared nothing, so only its own word for no difference passes.
  if [ "$missing" = none ]; then pass; else fail "the reader's list of git's own commands lacks names the design round guard holds: $missing"; fi
else
  fail "the design round guard's rules are not beside the hooks, so the two lists of git's own commands were not compared: $RULES"
fi

echo "merge-unplaced-git: the first filter sends each on (#5456)"

. "$HOOK_DIR/lib/merge-first-words.sh"
sent() {  # $1 = command, $2 = what
  if mfw_may_merge "$(printf '{"tool_name":"Bash","tool_input":{"command":%s}}' "$(json "$1")")"; then pass
  else fail "the first filter drops $2 before any gate loads the reader: $1"; fi
}
dropped() {  # $1 = command, $2 = what
  if mfw_may_merge "$(printf '{"tool_name":"Bash","tool_input":{"command":%s}}' "$(json "$1")")"; then fail "control: the first filter sends on $2: $1"
  else pass; fi
}
sent "git \$(printf 'pu%s' sh) $TO" "a git command that holds no word push"
sent "git p $TO" "an alias"
sent "GIT p $TO" "git's name in capitals"
sent "{g..g}it pus{h..h} $TO" "a brace range that holds no word of git's"
dropped "ls -la" "a command that names no git"
dropped "npm test" "a test run"

echo "merge-unplaced-git: refused by every merge gate (#5456)"

count=0
while IFS= read -r h; do
  [ -n "$h" ] || continue
  count=$((count + 1))
  while IFS= read -r x; do
    [ -n "$x" ] || continue
    x="${x//@P@/$P}"
    out="$(gate "$h" "$FEAT" "$x")"
    if refused "$out"; then pass; else fail "$h let through [$x]: $out"; fi
  done <<'ROWS'
git pus{h..h} origin HEAD:main
git -c alias.p=@P@ p origin HEAD:main
git --attr-source HEAD~0 @P@ origin HEAD:main
GIT @P@ origin HEAD:main
{{git,},} @P@ origin HEAD:main
echo @P@ origin HEAD:main | xargs git
git -C $(echo .) pu"s"h origin HEAD:main
git $(echo @P@) origin HEAD:main
git $(printf 'pu%s' sh) origin HEAD:main
{g..g}it pus{h..h} origin HEAD:main
ROWS
  # A command that holds none of it is left alone by the same gate.
  for x in "git status" "git -C \"\$(pwd)\" log -1" "git diff --name-only | xargs git add"; do
    out="$(gate "$h" "$FEAT" "$x")"
    if refused "$out"; then fail "control: $h refused [$x]: $out"; else pass; fi
  done
done <<< "$merge_gates"
if [ "$count" -gt 0 ]; then pass; else fail "no merge gate was listed, so the rows above were asked of none"; fi

echo "merge-unplaced-git: a brace range that makes only arguments changes no hook's answer (#5456)"

# lib/brace-pair.sh counts a range as a pair, so a hook that asks it reads on for a range where a
# command with no pair stops at the hook's first filter. Each hook the block registers on a Bash
# command, listed from the block and never by hand, is handed an everyday command with a range
# and the same command with the words written out, and has to answer the two alike.
held() { local ask='"permissionDecision": *"ask"'; refused "$1" || [[ "$1" =~ $ask ]]; }
bash_hooks="$(jq -r '.hooks.PreToolUse[]? | select((.matcher // "") | test("(^|[|])Bash($|[|])")) | .hooks[]? | .command' "$SETTINGS_FILE" 2>/dev/null \
  | sed 's#[[:space:]].*$##; s#.*/##' | sort -u)"
count=0; asks_pair=0
while IFS= read -r h; do
  [ -n "$h" ] || continue
  if [ ! -f "$HOOK_DIR/$h" ]; then fail "the block registers $h on Bash, and the hooks folder holds no such file"; continue; fi
  count=$((count + 1))
  if grep -q 'bp_holds_pair' "$HOOK_DIR/$h"; then asks_pair=$((asks_pair + 1)); fi
  while IFS='|' read -r ranged plain; do
    [ -n "$ranged" ] || continue
    a=passed; if held "$(gate "$h" "$FEAT" "$ranged")"; then a=held; fi
    b=passed; if held "$(gate "$h" "$FEAT" "$plain")"; then b=held; fi
    if [ "$a" = "$b" ]; then pass; else fail "$h answers the range ($a) and the words written out ($b) differently: [$ranged] and [$plain]"; fi
  done <<'ROWS'
for i in {1..3}; do echo $i; done|for i in 1 2 3; do echo $i; done
echo {1..3}|echo 1 2 3
touch notes-{1..3}.txt|touch notes-1.txt notes-2.txt notes-3.txt
ROWS
done <<< "$bash_hooks"
if [ "$count" -gt 0 ]; then pass; else fail "no hook on Bash was listed, so the rows above were asked of none"; fi
if [ "$asks_pair" -gt 0 ]; then pass; else fail "no hook listed asks the pair test in its own file, so the listing missed the hooks these rows are for"; fi
# The control on the instrument: a held answer is seen as one, so equal answers above are not two
# readings that can only ever say passed.
# The command is set in a variable first: bash 3.2 expands a brace written inside quotes inside a
# quoted substitution, and the gate would be handed a plain push.
x="git pus{h..h} $TO"
out="$(gate block-red-merge.sh "$FEAT" "$x")"
if held "$out"; then pass; else fail "control: a refused command is not seen as held: $out"; fi
if held "$(gate block-red-merge.sh "$FEAT" "echo 1 2 3")"; then fail "control: a plain echo is seen as held"; else pass; fi

mpr_harness_result
