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

echo "merge-unplaced-git: the shell's own arguments, at the top level and in a function (#5456)"

# In a typed command nothing reads the shell's own arguments, so git with them as its subcommand
# is refused wherever it stands. No text beside it changes that, and no function around it:
# where a body starts and ends is not read well enough to say whose arguments they are.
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
# The arguments set first, then a function whose body holds a brace that closes nothing: a
# brace the shell expands, a lone one, one in an assignment or inside a substitution. A count
# of braces places the git command inside the function for each of these.
SET="set -- $P $TO"
AT="git \"\$@\""
unplaced "$SET; f() { cp a.{txt,bak}; }; $AT" "$WORD" "own arguments after a function that copies to a name in braces"
unplaced "$SET; f() { echo {a,b}; }; $AT" "$WORD" "own arguments after a function with a brace list"
unplaced "$SET; f() { echo x/{a,b}/y; }; $AT" "$WORD" "own arguments after a function with a brace list inside a path"
unplaced "$SET; f() { echo {; }; $AT" "$WORD" "own arguments after a function with a lone opening brace"
unplaced "$SET; f() { echo '{' {; }; $AT" "$WORD" "own arguments after a function with a quoted brace and a lone one"
unplaced "$SET; f() { for x in {; do :; done; }; $AT" "$WORD" "own arguments after a function that loops over a lone brace"
unplaced "$SET; f() { [[ x == { ]]; }; $AT" "$WORD" "own arguments after a function that tests against a lone brace"
unplaced "$SET; f() { X={ true; }; $AT" "$WORD" "own arguments after a function with an assignment that ends in a brace"
unplaced "$SET; f() { X={ Y={ true; }; $AT" "$WORD" "own arguments after a function with two such assignments"
unplaced "$SET; f() { x=a{ echo; }; $AT" "$WORD" "own arguments after a function with an assignment that ends in a letter and a brace"
unplaced "$SET; f() { x={; }; $AT" "$WORD" "own arguments after a function whose only command assigns a brace"
unplaced "$SET; f() { :; x={; }; $AT" "$WORD" "own arguments after a function whose second command assigns a brace"
unplaced "$SET; f() { :; X={ true; }; $AT" "$WORD" "own arguments after a function whose second command has an assignment that ends in a brace"
unplaced "$SET; f() { git={ git status; }; $AT" "$WORD" "own arguments after a function with a brace assigned in front of a git command"
unplaced "$SET; f() { a={ b; }; g() { :; }; $AT" "$WORD" "own arguments after two functions, the first with a brace assigned"
unplaced "$SET; f() { >{ :; }; $AT" "$WORD" "own arguments after a function with a redirection to a brace"
unplaced "$SET; f() { x=\$( { :; } ); }; $AT" "$WORD" "own arguments after a function with a group inside a substitution"
unplaced "$SET; f() { :; x=\$( { :; } ); }; $AT" "$WORD" "own arguments after a function whose second command holds a group inside a substitution"
unplaced "$SET; f() { :; x=( { ); }; $AT" "$WORD" "own arguments after a function with a brace in an array"
unplaced "set -- p $TO; f() { X={ true; }; git -c alias.p=$P \"\$@\"" "$WORD" "own arguments behind an alias, after a function with a brace assigned"
unplaced "$SET; f() { X={ true; }; git \$1 $TO" "$WORD" "the first own argument, after a function with a brace assigned"
unplaced "$SET; f() { X={ true; }; git \"\$1\" \"\$2\" \"\$3\"" "$WORD" "three own arguments, after a function with a brace assigned"
unplaced "$SET; f() { X={ true; }; git \$*" "$WORD" "own arguments written with a star, after a function with a brace assigned"
unplaced "bash -c '$SET; f() { echo {a,b}; }; $AT'" "$WORD" "the same in a string bash is handed"
unplaced "bash -c 'f() { echo {a,b}; }; $AT' _ $P $TO" "$WORD" "the same in a string bash is handed, with the words behind it"
unplaced "zsh -c '$SET; f() { echo {a,b}; }; $AT'" "$WORD" "the same in a string zsh is handed"
unplaced "sh -c '$SET; f() { echo {a,b}; }; $AT'" "$WORD" "the same in a string sh is handed"
unplaced "eval '$SET; f() { echo {a,b}; }; $AT'" "$WORD" "the same in a string eval is handed"
# Inside a function's body it is refused the same way, whatever the call hands it.
unplaced "f() { git \"\$@\"; }; f status" "$WORD" "a function that runs git with the words of its call"
unplaced "f() { git \"\$@\"; }" "$WORD" "a function that runs git with the words of its call, not called"
unplaced $'f() {\n  git "$@"\n}\nf status' "$WORD" "a function over lines that runs git with the words of its call"
unplaced $'f()\n{\n  git "$@"\n}\nf status' "$WORD" "a function whose brace opens on the next line"
unplaced "function f { git \"\$@\"; }; f status" "$WORD" "a function written with the word function"
unplaced "f() { { git \"\$@\"; }; }; f status" "$WORD" "git with the words of the call, in a group inside the function"
unplaced "f() { g() { git \"\$@\"; }; g \"\$@\"; }; f status" "$WORD" "git with the words of the call, in a function inside the function"
unplaced "f() { :; }; g() { git \"\$@\"; }; g status" "$WORD" "the second of two functions"
unplaced "f() { git \"\$1\"; }; f status" "$WORD" "a function that runs git with the first word of its call"
unplaced "f() { git \$*; }; f status" "$WORD" "a function that runs git with its words written with a star"
unplaced "g() { git -C \"\$1\" \"\${@:2}\"; }; g . status" "$WORD" "a function that hands git all but its first word"
unplaced "f() { set -e; git \"\$@\"; }; f status" "$WORD" "a function that sets an option of the shell"
unplaced "f() { local d=\"\$1\"; shift; git -C \"\$d\" \"\$@\"; }; f . status" "$WORD" "a function that shifts its arguments"
unplaced "f() { cd \"\$1\" && shift && git \"\$@\"; }; f . status" "$WORD" "a function that changes folder and shifts its arguments"
unplaced "f() { out=\$(git \"\$@\"); echo \"\$out\"; }; f status" "$WORD" "a function that runs git with the words of its call inside a substitution"
unplaced "f() { (git \"\$@\"); }; f status" "$WORD" "a function that runs git with the words of its call in a subshell"
unplaced "f() ( git \"\$@\" ); f status" "$WORD" "a function whose body is a subshell"
unplaced "f() if true; then git \"\$@\"; fi; f status" "$WORD" "a function whose body opens no brace"
unplaced "f() { set -- $P; git \"\$@\" $TO; }; f" "$WORD" "a function that sets its own arguments"
unplaced "f() { eval 'set -- $P'; git \"\$@\" $TO; }; f" "$WORD" "a function that runs an eval, which may set its arguments"
unplaced "f() { argv=($P $TO); git \"\$@\"; }; f" "$WORD" "a function that gives itself arguments as zsh does"
unplaced "f() { git \"\$@\"; }; set -- $P $TO; f \"\$@\"" "$WORD" "a function handed the shell's own arguments"
unplaced "g() { git \"\$@\"; }; g p $TO" "$WORD" "a function handed an alias and a refspec"
unplaced "bash -c 'f() { git \"\$@\"; }; f status'" "$WORD" "a function in a string bash is handed"
unplaced "f() { git \"\$@\"; }; f status" "write the git command out where the function is called" "the sentence for own arguments says what to do about a function"
refused_untold "f() { git \"\$@\"; }; f $P $TO" "a call that hands a function the words of a push, which the reading of calls refuses"
# What stays as it was: a function that takes a folder and writes the subcommand out, a function
# that runs its words as a command, and a script file, where its own arguments and those of its
# functions are left unread.
still "f() { git -C \"\$1\" status; }; f ." "a function that writes its subcommand out and takes the folder from its call"
still "run() { echo \"+ \$*\"; \"\$@\"; }; run git status" "a function that runs its words as a command, handed git status"
refused_untold "run() { \"\$@\"; }; run git $P $TO" "a function that runs its words as a command, handed a push"
still_script "git \"\$@\"" "a script file that runs git with its own arguments"
still_script "f() { git \"\$@\"; }"$'\n'"f status" "a function of a script file that runs git with the words of its call"

echo "merge-unplaced-git: in a trap's action and in a text a variable or a substitution holds (#5456)"

# The rule is asked wherever the push reading looks: of a trap's action, which the shell runs
# later, and of the command with each name it sets filled in, which is how a text held in a
# variable reaches eval, a shell's -c or a trap. A text a substitution makes is read by nothing,
# so one handed to eval, a shell or a trap is refused where it names git.
MADE="makes as the command runs"
unplaced "$SET; trap 'git \"\$@\"' EXIT" "$WORD" "own arguments in a trap's action"
unplaced "$SET; trap 'git \$*' 0" "$WORD" "own arguments written with a star in a trap's action"
unplaced "$SET; trap 'git \"\$@\"' ERR; false" "$WORD" "own arguments in a trap set for an error"
unplaced "$SET; trap -- 'git \"\$@\"' EXIT INT" "$WORD" "own arguments in a trap's action behind a double dash, set for two signals"
unplaced "$SET; builtin trap 'git \"\$@\"' EXIT" "$WORD" "own arguments in a trap's action behind builtin"
unplaced "trap 'git pus{h..h} $TO' EXIT" "$WORD" "a brace range in a trap's action"
unplaced "trap 'git p $TO' EXIT" "$ALIAS" "an alias in a trap's action"
unplaced "trap 'git \$(echo pu)sh $TO' EXIT" "$WORD" "a subcommand a substitution makes, in a trap's action"
unplaced "trap 'GIT p $TO' EXIT" "$CAPS" "git's name in capitals in a trap's action"
unplaced "trap 'echo done; git p $TO' EXIT" "$ALIAS" "an alias behind another command in a trap's action"
unplaced "trap \"git p $TO\" EXIT; git status" "$ALIAS" "an alias in a trap's action in double quotes, in front of another command"
unplaced "c='git p $TO'; trap \"\$c\" EXIT" "$ALIAS" "an alias in a variable that is a trap's action"
unplaced "trap \"\$(echo 'git p $TO')\" EXIT" "$MADE" "a trap's action a substitution makes, which names git"
# A variable written bare is cut into words by bash and kept one word by zsh, so the words
# behind the action's first are read as the action too, as the push reading reads them.
unplaced "c='git p $TO'; trap \$c EXIT" "$ALIAS" "an alias in a variable written bare as a trap's action"
unplaced "$SET; c='git \"\$@\"'; trap \$c EXIT" "$WORD" "own arguments in a variable written bare as a trap's action"
unplaced "c='git pus{h..h} $TO'; trap \${c} EXIT" "$WORD" "a brace range in a variable written bare in braces as a trap's action"
unplaced "c='git p $TO'; trap -- \$c EXIT INT" "$ALIAS" "an alias in a bare variable as a trap's action behind a double dash, set for two signals"
unplaced "c='command git p $TO'; trap \$c EXIT" "$ALIAS" "an alias behind command in a bare variable as a trap's action"
unplaced "c='git p $TO'; f() { trap \$c RETURN; }; f" "$ALIAS" "an alias in a bare variable as a trap's action set inside a function"
unplaced "c='git p $TO'; bash -c \"trap \$c EXIT\"" "$ALIAS" "an alias in a bare variable as a trap's action in a shell's string"
unplaced "trap git p $TO EXIT" "$ALIAS" "a trap whose action is written with no quotes, which the push reading reads whole"
unplaced "$SET; c='git \"\$@\"'; eval \"\$c\"" "$WORD" "own arguments in a variable eval runs"
unplaced "$SET; c='git \"\$@\"'; eval \$c" "$WORD" "own arguments in a variable eval runs, written bare"
unplaced "c='git \"\$@\"'; bash -c \"\$c\" _ $P $TO" "$WORD" "own arguments in a variable a shell runs, the words behind it"
unplaced "c='git pus{h..h} $TO'; eval \"\$c\"" "$WORD" "a brace range in a variable eval runs"
unplaced "c='git p $TO'; eval \"\$c\"" "$ALIAS" "an alias in a variable eval runs"
unplaced "c='git p $TO'; bash -c \"\$c\"" "$ALIAS" "an alias in a variable a shell runs"
unplaced "c='GIT pu\"s\"h $TO'; eval \"\$c\"" "$CAPS" "git's name in capitals in a variable eval runs"
unplaced "G=git; \$G p $TO" "$ALIAS" "an alias behind a program the command names in a variable"
unplaced "s=p; c=\"git \$s $TO\"; eval \"\$c\"" "$ALIAS" "an alias in a variable held in a variable eval runs"
unplaced "$SET; eval \"\$(echo 'git \"\$@\"')\"" "$MADE" "own arguments in a text a substitution hands eval"
unplaced "eval \"\$(echo 'git p $TO')\"" "$MADE" "an alias in a text a substitution hands eval"
unplaced "eval \`echo git p $TO\`" "$MADE" "an alias in a text backquotes hand eval"
unplaced "bash -c \"\$(echo 'git p $TO')\"" "$MADE" "an alias in a text a substitution hands a shell"
unplaced "eval \"\$(echo 'git $P $TO')\"" "$MADE" "a push in a text a substitution hands eval, which no reading saw"
unplaced "eval \"\$(echo 'git p $TO')\"" "as a command of its own" "the sentence for a text made as the command runs says how to write it"
unplaced "c=\$(echo 'git p $TO'); eval \"\$c\"" "$MADE" "an alias in a variable a substitution fills, which eval runs"
unplaced "eval \"\$(git rev-parse --sq-quote a b)\"" "$MADE" "an eval of what a git command prints, which nothing reads"
unplaced "f() { trap 'git p $TO' EXIT; }; f" "$ALIAS" "an alias in a trap's action set inside a function"
unplaced "d=\$(pwd); git -C \$d status" "$FRONT" "a folder in a variable that holds a substitution, used bare in front of the subcommand"
unplaced "d=\$(pwd); git -C \$d status" "as git -C \"\$dir\" status" "the sentence for that says to quote the variable"
unplaced "REPO=\$(git rev-parse --show-toplevel) && git -C \$REPO log -1" "$FRONT" "a folder a git command prints, held in a variable and used bare"
unplaced "d=\$(echo '. $P $TO --'); git -C \$d status" "$FRONT" "a push in what a substitution gives a folder variable, which bash cuts into words where it is used bare"
# The push reading's own sentence stands where it refuses.
refused_untold "trap 'git $P $TO' EXIT" "a push written out in a trap's action, which the push reading refuses"
refused_untold "c='git $P $TO'; eval \"\$c\"" "a push written out in a variable eval runs, which the push reading refuses"
# Left alone: an action or a text whose git command is placed, and one that names no git.
still "trap 'git status' EXIT" "a trap whose action is git status"
still "trap 'git -C \"\$(pwd)\" worktree prune' EXIT; git status" "a trap whose action is a placed git command with a quoted substitution"
still "trap 'rm -f \"\$tmp\"' EXIT; git status" "a trap that removes a file, beside git status"
still "cleanup() { rm -rf \"\$d\"; }; trap cleanup EXIT; git status" "a trap that names a function"
still "trap - EXIT; git status" "a trap put back, beside git status"
still "trap '' INT; git fetch origin" "a signal ignored, beside git fetch"
still "trap -p; git status" "traps listed, beside git status"
still "trap 'git status' EXIT INT TERM" "a trap whose action is git status, set for three signals"
still "trap cleanup EXIT INT TERM; git status" "a trap that names a function, set for three signals"
still "c='git status'; trap \$c EXIT" "git status in a variable written bare as a trap's action"
still "t=/tmp/x; trap 'git stash pop' EXIT INT; rm -f \"\$t\"" "a placed git command in a trap set for two signals, beside a variable the command sets"
still "c='git status'; eval \"\$c\"" "git status in a variable eval runs"
still "c='git status --short'; bash -c \"\$c\"" "git status in a variable a shell runs"
still "G=git; \$G status" "git status behind a program the command names in a variable"
still "eval \"\$c\"" "an eval of a variable the command never sets, which nothing reads"
# NOT READ, and recorded so a change to it is seen: git's name built from two names the command
# sets. The word never stands whole, so the first filter drops the command and nothing fills it.
still "a=gi; b=t; \$a\$b p $TO" "not read: a program's name built from two names the command sets"
still "a=gi; b=t; eval \"\$a\$b p $TO\"" "not read: a text handed to eval whose first word is built from two names"
still "a=gi; b=t; bash -c \"\$a\$b p $TO\"" "not read: a text handed to a shell whose first word is built from two names"
still "a=gi; b=t; trap \"\$a\$b p $TO\" EXIT" "not read: a trap's action whose first word is built from two names"
still "trap \"\$c\" EXIT" "a trap whose action is a variable the command never sets, which nothing reads"
still "d=/tmp/x; git -C \$d status" "a folder in a variable that holds plain text, used bare"
still "b=feature; git checkout \"\$b\"" "a branch in a variable"
still "d=\"\$(pwd)\"; git -C \"\$d\" status" "a folder a quoted substitution gives a variable"
still "REPO=\$(git rev-parse --show-toplevel) && git -C \"\$REPO\" log -1" "a folder a git command prints, held in a variable and used in double quotes"
still "b=\$(git branch --show-current); git log origin/\$b -1" "a branch a git command prints, used bare behind the subcommand"
still "msg='say git p here'; git commit -m \"\$msg\"" "a message in a variable that holds the letters"
still "eval \"\$(ssh-agent -s)\"; git fetch origin" "an eval of a substitution that names no git, beside git fetch"
still "eval \"\$(/opt/homebrew/bin/brew shellenv)\"" "an eval of brew's settings"
still "sh -c \"\$(curl -fsSL https://raw.githubusercontent.com/o/r/HEAD/install.sh)\"" "a shell handed a substitution whose address holds the letters in a longer name"
still "eval \"\$(echo 'ls .git')\"" "an eval of a substitution that names the .git folder and no git command"
unplaced_script "trap 'git p $TO' EXIT" "$ALIAS" "an alias in a trap's action"
unplaced_script "eval \"\$(echo 'git p $TO')\"" "$MADE" "an alias in a text a substitution hands eval"
still_script "trap 'git \"\$@\"' EXIT" "a script file's own arguments in a trap's action"
still_script "trap 'git status' EXIT"$'\n'"git status" "a trap whose action is git status"
still_script "eval \"\$(ssh-agent -s)\""$'\n'"git fetch origin" "an eval of a substitution that names no git"

echo "merge-unplaced-git: in a script file (#5456)"

refused_script "git pus{h..h} $TO" "a subcommand of git written with a brace" "a brace range"
# A variable or an array written in braces is no brace the shell expands, and a script that holds
# one in the subcommand's place may push nothing: the sentence says what was read and no more.
unplaced_script "OPTS=(-c core.quotePath=false)"$'\n'"git -C \"\$dir\" \"\${OPTS[@]}\" config -l" "$WORD" "an array of options in the subcommand's place"
if holds "$MT_API_WHY" "pushes with" || holds "$MT_API_WHY" "written with a brace"; then fail "the sentence for an array in the subcommand's place, in a script file, says the script pushes or names a brace: $MT_API_WHY"; else pass; fi
unplaced_script "git \${SUB} origin x" "$WORD" "a variable in braces as the subcommand"
refused_script "git \"\${OPTS[@]}\"{a,b} x" "a subcommand of git written with a brace" "an array beside a pair of braces the shell expands"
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
