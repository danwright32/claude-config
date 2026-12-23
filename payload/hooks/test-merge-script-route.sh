#!/usr/bin/env bash
# Tests for a merge inside a script file the command runs (claude-config#3772). The shared reader
# (lib/merge-target.sh) reads each shell script a command runs, and a script that merges a pull
# request is a merge whose pull request nothing can name, so every gate refuses it by the path it
# already has for an API merge it cannot name (mt_api_merge_untold). The installed
# lib/merge-when-ready.sh is the one script that may merge, known by being the file beside the
# reader, never by its name.
#
# Run: bash ~/.claude/hooks/test-merge-script-route.sh
#
# First the reader's answers, asked of the library itself, and the first filter's with python3 and
# jq missing. Then every merge gate the hooks block registers, handed a command that runs a merging
# script as a hook payload: a gate whose first filter leaves before the reader loads, or that asks
# the reader without the session's directory, lets the command through, and its row fails. The
# sections after that hold what the gates do with a payload they cannot read as a call, what the
# reader makes of a long text whose newlines read turned to spaces (mt__flat), and what a long
# script costs, counted as work and never as seconds: how many times one reading of it starts the
# word reader, with its commands that hold a substitution and name a push read in one start, and
# how many times its pushes ask git about their folder, counted as starts of a stand in for git:
# once for a folder, however many pushes run there. A script's pushes that hold a substitution are
# emptied several to a start as well (the reader's bare-each mode, which prints for each command
# what its bare mode prints for that command alone), each kept or dropped as when it is emptied
# with a start of its own, and nothing is taken from a start that fails or answers for fewer
# commands than it was handed. Then how the work grows when the script or the names it sets
# double, and what finding a command among the records kept costs (ps__record_of): work that
# grows in step with the commands looked up, each found at the lowest place its text is kept at,
# lines that differ only in the signs between their letters included, with only such lines
# paying for the finer number they are then found by. A text is filed and found by its number in
# lists spread over arrays, none holding more than a small share of them, so the walk bash 3.2
# makes to a place of an array does not grow with every number kept. The commands read several to a start are kept as each is kept read alone, field
# for field. A long script is not copied once for each command it holds: the
# bytes of arguments standing in a function at each call it makes, for the gate's whole
# question, grow in step with the script. Then the one cost a count of work cannot see,
# measured in the shell's own processor time: what a script twice as long costs when each command
# costs more the more is kept. Last, what every gate says with a library of
# the first filter missing, with nothing to cut a command into words (lib/shell-words.py taken
# away), and with a library of the reader missing.

# git keeps every push of this suite on this machine. It stays the first line of code and the
# variable is named nowhere else, or the merge gates refuse the suite's run (lib/merge-target.sh).
export GIT_ALLOW_PROTOCOL=file
# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HOOK_DIR/lib/merge-script-route-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-script-route-harness.sh is missing, so there is no throwaway repository and no reader to ask. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

echo "merge-script-route: a script that merges (#3772)"

script ship.sh <<'EOF'
#!/usr/bin/env bash
echo building
gh pr merge 7 --squash
EOF
script plain.sh <<'EOF'
#!/usr/bin/env bash
echo building
gh pr view 7 --json mergeable
git merge-base main HEAD
echo "then run gh pr merge 7"
# gh pr merge 7 is what comes after
EOF

merges 'bash ./ship.sh' 'ship.sh' "a script handed to bash"
merges './ship.sh' 'ship.sh' "a script run by its path"
merges 'sh ship.sh' 'ship.sh' "a script handed to sh with no folder in its name"
merges 'source ./ship.sh' 'ship.sh' "a sourced script"
merges '. ./ship.sh' 'ship.sh' "a script sourced with a dot"
merges "bash $REPO/ship.sh" 'ship.sh' "a script by its full path"
merges 'echo start && ./ship.sh' 'ship.sh' "a script after another command"
merges 'env CI=1 ./ship.sh' 'ship.sh' "a script behind env"
merges "bash -c './ship.sh'" 'ship.sh' "a script run from a shell's string"
merges 'cd sub && ../ship.sh' 'ship.sh' "a script named from a folder the command moves to"
merges 'if true; then ./ship.sh; fi' 'ship.sh' "a script inside an if"
merges '../ship.sh' 'ship.sh' "a script named from the session's folder, not the repository's root" "$REPO/sub"
nomerge 'bash ./plain.sh' "a script that only reads, and names a merge in an echo and a comment,"
nomerge './plain.sh' "the same script run by its path"
nomerge 'bash ./nope.sh' "a script file that is not there"
nomerge 'ls ./ship.sh' "a merging script that is only listed"
nomerge 'cat ship.sh | wc -l' "a merging script that is only read"
# A shell told only to check a script's syntax runs none of it.
nomerge 'bash -n ./ship.sh' "a merging script handed to bash -n, which only checks its syntax,"
nomerge 'bash -xn ./ship.sh' "the same with -n beside another flag in one cluster"
nomerge 'bash -x -n ./ship.sh' "the same with -n after another flag"
nomerge 'sh -n ship.sh' "the same handed to sh -n"
nomerge 'zsh -n ./ship.sh' "the same handed to zsh -n"
nomerge 'bash -o noexec ./ship.sh' "the same with the option spelled noexec"
nomerge 'bash -n -- ./ship.sh' "the same with the options ended before the file"
nomerge 'bash -n ./ship.sh -x' "the same with a word handed to the script after it"
nomerge 'bash -n -o errexit ./ship.sh' "the same with an option the reading knows by name after it"
nomerge 'bash -o errexit -n ./ship.sh' "the same with that option before it"
nomerge 'bash -n +x ./ship.sh' "the same with a flag written with a plus after it"
merges 'bash -n -o monitor ./ship.sh' 'ship.sh' "a syntax check beside an option name the reading does not know"
merges 'bash ./ship.sh -n' 'ship.sh' "a script handed -n as its own word"
merges "bash -c 'echo -n hi; ./ship.sh'" 'ship.sh' "a script run beside an echo -n in a shell's string"
merges 'bash -n +n ./ship.sh' 'ship.sh' "a script whose syntax check is turned off again"
merges 'bash -n +o noexec ./ship.sh' 'ship.sh' "the same turned off by the option's name"
merges 'bash -in ./ship.sh' 'ship.sh' "a script whose -n shares a cluster with a flag this reading does not know"
merges 'bash -n ./plain.sh; ./ship.sh' 'ship.sh' "a script run after another's syntax check"
merges 'bash -n ./ship.sh && bash ./ship.sh' 'ship.sh' "a script run after its own syntax check"
merges 'bash --rcfile -n ./ship.sh' 'ship.sh' "a script whose -n is the value of another option"

# The session's directory is how a relative name is found, and a caller that hands none asks only
# about the command as written, as every caller did before.
( MT_SESSION_DIR=""
  if mt_is_pr_merge "bash $REPO/ship.sh" || mt_runs_merge "bash $REPO/ship.sh"; then exit 1; fi ) \
  && pass || fail "a caller that hands no session directory had a script read for it"

echo "merge-script-route: every way a script can merge (#3772)"

script api.sh <<'EOF'
gh api -X PUT repos/acme/widget/pulls/7/merge
EOF
merges './api.sh' 'api.sh' "a script that merges through the GitHub API"
script var.sh <<'EOF'
X=gh
echo ready
$X pr merge 7 --squash
EOF
merges './var.sh' 'var.sh' "a script whose merge is built in a variable"
script unset.sh <<'EOF'
$GH pr merge 7 --squash
EOF
merges './unset.sh' 'unset.sh' "a script whose program is a variable it never sets"
script curl.sh <<'EOF'
curl -X PUT -H "Authorization: Bearer $TOKEN" https://api.github.com/repos/acme/widget/pulls/7/merge
EOF
merges './curl.sh' 'curl.sh' "a script that merges with curl"
script gql.sh <<'EOF'
curl -s https://api.github.com/graphql -d @body.json
EOF
merges './gql.sh' 'gql.sh' "a script sending GitHub a GraphQL document from a file, where neither spells a merge,"
script gqlread.sh <<'EOF'
curl -s https://api.github.com/graphql -d '{"query":"query { viewer { login } }"}'
EOF
nomerge './gqlread.sh' "a script sending GitHub a query written in it"
script tool.sh <<'EOF'
./scripts/merge-when-green.sh 7
EOF
merges './tool.sh' 'tool.sh' "a script that runs a repository's own merge tool"
script inner.sh <<'EOF'
bash -c 'gh pr merge 7'
EOF
merges './inner.sh' 'inner.sh' "a script whose merge is in a shell's string"
script fn.sh <<'EOF'
land() {
  if [ -n "$1" ]; then
    gh pr merge "$1" --squash
  fi
}
land 7
EOF
merges './fn.sh' 'fn.sh' "a script whose merge is in a function"
script outer.sh <<'EOF'
echo first
bash ./ship.sh
EOF
merges './outer.sh' 'ship.sh' "a script that runs a script that merges"
# What a heredoc holds is text. Its body is no command, and the commands after it still are.
script after-heredoc.sh <<'EOF'
cat > notes.txt <<NOTES
nothing here
NOTES
gh pr comment 7 --body-file - <<BODY
ready
BODY
gh pr merge 7
EOF
merges './after-heredoc.sh' 'after-heredoc.sh' "a script whose merge follows two heredocs"
script only-heredoc.sh <<'EOF'
gh pr comment 7 --body-file - <<BODY
please merge this, or run gh pr merge 7
BODY
echo done
EOF
nomerge './only-heredoc.sh' "a script that names a merge only in a heredoc's body"
# A heredoc opened by a command the reader keeps, here for the merge its marker names, ends where
# the script ends it: the command after it is read as the command it is, a merge or an echo.
script kept-heredoc.sh <<'EOF'
gh pr comment 7 --body-file - <<merge_note
ready when the checks are
merge_note
gh pr merge 7
EOF
merges './kept-heredoc.sh' 'kept-heredoc.sh' "a script whose merge follows a heredoc the reader keeps"
script kept-heredoc-echo.sh <<'EOF'
gh pr comment 7 --body-file - <<merge_note
ready when the checks are
merge_note
echo "next; gh pr merge 7 is for later"
EOF
nomerge './kept-heredoc-echo.sh' "a script that only writes a merge out after a heredoc the reader keeps"
# A script that hands gh its own arguments merges when the command tells it to.
script ghx.sh <<'EOF'
gh "$@"
EOF
merges './ghx.sh pr merge 7' 'ghx.sh' "a script that passes its arguments to gh, told to merge"
nomerge './ghx.sh pr view 7' "the same script told to view"
# curl sent to an address the script holds in a variable.
script curl-var.sh <<'EOF'
U=https://api.github.com/repos/acme/widget/pulls/7/merge
echo sending
curl -X PUT -H "Authorization: Bearer $TOKEN" "$U"
EOF
merges './curl-var.sh' 'curl-var.sh' "a script that merges with curl, the address in a variable"
script curl-split.sh <<'EOF'
API=https://api.github.com
URL="$API/repos/acme/widget/pulls/7/merge"
wget --method=PUT "$URL"
EOF
merges './curl-split.sh' 'curl-split.sh' "a script that merges with wget, the address in a variable whose value holds another"
script curl-read.sh <<'EOF'
U=https://api.github.com/repos/acme/widget/pulls/7/merge
curl -s -H "Authorization: Bearer $TOKEN" "$U"
EOF
nomerge './curl-read.sh' "a script that only reads whether a pull request is merged, the address in a variable"

echo "merge-script-route: gh handed all an array or \"\$@\" holds (#3772)"

# A script that hands gh its words from "$@" or an array is read with the words they hold, where
# the script's own text and the commands that run it give them. Each of these scripts also names a
# merge in a line the reading keeps, so the question is asked of it.
mkdir -p "$REPO/a3"
script a3/wrap.sh <<'EOF'
#!/usr/bin/env bash
MODE="after the merge"
gh "$@"
EOF
nomerge 'bash ./a3/wrap.sh pr view 7' "a script that hands gh its own words, run with words that read,"
nomerge 'bash ./a3/wrap.sh' "the same script run with no words"
nomerge 'printf x | bash ./a3/wrap.sh' "the same script fed its input and no words"
merges 'bash ./a3/wrap.sh pr merge 7' 'wrap.sh' "the same script run with a merge's words"
merges './a3/wrap.sh pr merge 7 2>&1' 'wrap.sh' "the same with a redirection after the words"
merges 'bash ./a3/wrap.sh -R acme/widget pr merge 7' 'wrap.sh' "the same with a repository in front of the merge"
merges 'bash ./a3/wrap.sh pr "$VERB" 7' 'wrap.sh' "the same script handed an action in a variable"
merges 'bash ./a3/wrap.sh pr "$(echo merge)" 7' 'wrap.sh' "the same script handed words from a substitution, which are not read,"
script a3/twice.sh <<'EOF'
./a3/wrap.sh pr view 7
./a3/wrap.sh pr merge 7
EOF
merges 'bash ./a3/twice.sh' 'wrap.sh' "a script run twice by another, the second time with a merge's words,"
script a3/inherit.sh <<'EOF'
. ./a3/wrap.sh
EOF
merges 'bash ./a3/inherit.sh pr merge 7' 'wrap.sh' "a sourced script, which has the words of the script that sources it,"
nomerge 'bash ./a3/inherit.sh pr view 7' "the same sourced script with words that read"
script a3/shift.sh <<'EOF'
LABEL=merged
shift
gh "$@"
EOF
merges 'bash ./a3/shift.sh x pr merge 7' 'shift.sh' "a script that drops its first word and hands gh the rest"
nomerge 'bash ./a3/shift.sh x pr view 7' "the same script with words that read"
script a3/set.sh <<'EOF'
set -- pr merge 7
gh "$@"
EOF
merges 'bash ./a3/set.sh' 'set.sh' "a script that sets its own words to a merge"
script a3/setview.sh <<'EOF'
NOTE="no merge here"
set -euo pipefail
set -- pr view 7
gh "$@"
EOF
nomerge 'bash ./a3/setview.sh' "a script that sets its own words to a read"

script a3/fn.sh <<'EOF'
note="after the merge"
run_gh() { if [ -n "$tok" ]; then GH_TOKEN="$tok" gh "$@"; else gh "$@"; fi; }
say() { printf '%s\n' "$*"; }
run_gh pr view 7 --json state
run_gh pr list --state open 2>/dev/null
say "could not merge $pr: $why"
say "$pr"
EOF
nomerge 'bash ./a3/fn.sh' "a function that hands gh its words, called only to read,"
nomerge 'bash ./a3/fn.sh pr merge 7' "the same script run with a merge's words, which its top level hands to nothing,"
script a3/fnkey.sh <<'EOF'
function run_gh {
  gh "$@"
}
run_gh pr merge 7
EOF
merges 'bash ./a3/fnkey.sh' 'fnkey.sh' "a function written with the function word, called with a merge,"
script a3/fnbrace.sh <<'EOF'
run_gh()
{
  gh "$@"
}
run_gh pr merge 7
EOF
merges 'bash ./a3/fnbrace.sh' 'fnbrace.sh' "a function whose brace is on the next line, called with a merge,"
script a3/fnline.sh <<'EOF'
wrap() { gh "$@"; }; wrap pr merge 7
EOF
merges 'bash ./a3/fnline.sh' 'fnline.sh' "a function defined and called with a merge on one line"
script a3/fntop.sh <<'EOF'
note="after the merge"
say() { printf '%s\n' "$*"; }
say hello
gh "$@"
EOF
merges 'bash ./a3/fntop.sh pr merge 7' 'fntop.sh' "a script that hands gh its own words after defining a function"
nomerge 'bash ./a3/fntop.sh pr view 7' "the same script run with words that read"
# Braces this reading does not pair leave the function a command sits in unknown, and a call of
# any function the script defines then counts.
script a3/fngroup.sh <<'EOF'
run_gh() {
  if true; then { echo a; echo b; }; fi
  gh "$@"
}
run_gh pr merge 7
EOF
merges 'bash ./a3/fngroup.sh' 'fngroup.sh' "a function called with a merge in a script whose braces are not paired by the reading"
script a3/srcfn.sh <<'EOF'
load() { . ./a3/wrap.sh; }
load pr merge 7
EOF
merges 'bash ./a3/srcfn.sh' 'wrap.sh' "a script sourced inside a function, whose words are that function's and are not read,"
script a3/byname.sh <<'EOF'
note="after the merge"
run_gh() { gh "$@"; }
fn=run_gh
"$fn" pr merge 7
EOF
merges 'bash ./a3/byname.sh' 'byname.sh' "a function called through a variable with a merge"
script a3/handed.sh <<'EOF'
note="after the merge"
run_gh() { gh "$@"; }
apply() { "$@"; }
apply run_gh pr merge 7
EOF
merges 'bash ./a3/handed.sh' 'handed.sh' "a function handed to another by name, whose calls of it are not read,"
script a3/fnprog.sh <<'EOF'
note="after the merge"
run_gh() { gh "$@"; }
"$SLEEP" 5
run_gh pr view 7
EOF
nomerge 'bash ./a3/fnprog.sh' "a function called only to read, beside a program in a variable handed no merge,"
script a3/arrvars.sh <<'EOF'
note="after the merge"
args=("$a" "$b" 7)
gh "${args[@]}"
EOF
merges 'bash ./a3/arrvars.sh' 'arrvars.sh' "an array whose subcommand is a variable, which leaves its words unread,"
merges 'bash ./a3/wrap.sh "$SUB" view 7' 'wrap.sh' "a script handed a subcommand in a variable"
script a3/arrlocal.sh <<'EOF'
note="after the merge"
a() { local -a args=(pr view 7); gh "${args[@]}"; }
b() { local -a args=(pr merge 7); echo "${args[@]}"; }
EOF
# The array's name is read across the whole file, so the second function's words count for the
# first: refused, though this script merges nothing.
merges 'bash ./a3/arrlocal.sh' 'arrlocal.sh' "two functions each with an array of one name, one holding a merge's words,"
script a3/fnmerge.sh <<'EOF'
run_gh() { gh "$@"; }
run_gh pr view 7
run_gh pr merge 7 --squash
EOF
merges 'bash ./a3/fnmerge.sh' 'fnmerge.sh' "a function that hands gh its words, called with a merge,"
script a3/fnvar.sh <<'EOF'
note="after the merge"
run_gh() { gh "$@"; }
run_gh pr "$verb" 7
EOF
merges 'bash ./a3/fnvar.sh' 'fnvar.sh' "a function that hands gh its words, called with an action in a variable,"
script a3/fnsub.sh <<'EOF'
note="after the merge"
run_gh() { gh "$@"; }
run_gh pr "$(cat verb)" 7
EOF
merges 'bash ./a3/fnsub.sh' 'fnsub.sh' "a function called with words from a substitution, which are not read,"
script a3/fnfwd.sh <<'EOF'
note="after the merge"
run_gh() { gh "$@"; }
main() { run_gh "$@"; }
main "$@"
EOF
nomerge 'bash ./a3/fnfwd.sh pr view 7' "a function that only hands its words on, in a script run with words that read,"
merges 'bash ./a3/fnfwd.sh pr merge 7' 'fnfwd.sh' "the same script run with a merge's words"
script a3/lib.sh <<'EOF'
STATE=merged
run_gh() { gh "$@"; }
EOF
nomerge 'source ./a3/lib.sh && run_gh pr view 7' "a sourced function called from the command with words that read"
merges 'source ./a3/lib.sh && run_gh pr merge 7' 'lib.sh' "a sourced function called from the command with a merge"
script a3/caller.sh <<'EOF'
. ./a3/lib.sh
run_gh pr merge 7
EOF
merges 'bash ./a3/caller.sh' 'lib.sh' "a sourced function called with a merge from the script that sources it"

script a3/arr.sh <<'EOF'
view() {
  local -a args=(pr view)
  [ -n "$pr" ] && args+=("$pr")
  args+=(--json state)
  gh "${args[@]}" 2>/dev/null
}
echo "ready to merge"
EOF
nomerge 'bash ./a3/arr.sh' "an array of a read's words handed to gh"
script a3/arrapi.sh <<'EOF'
sync() {
  local -a merge_args
  merge_args=(api -i -X POST "repos/$slug/merges" -f base=dev -f head=main -f "commit_message=Merge main into dev after #$num")
  resp="$(GH_TOKEN="$token" gh "${merge_args[@]}" 2>&1)"
}
EOF
nomerge 'bash ./a3/arrapi.sh' "an array asking the API to merge one branch into another, which is no pull request,"
script a3/arrmerge.sh <<'EOF'
args=(pr merge 7)
args+=(--squash)
gh "${args[@]}"
EOF
merges 'bash ./a3/arrmerge.sh' 'arrmerge.sh' "an array of a merge's words handed to gh"
script a3/arrpick.sh <<'EOF'
args=(pr)
[ -n "$dry" ] && args+=(view)
args+=(merge 7)
gh "${args[@]}"
EOF
merges 'bash ./a3/arrpick.sh' 'arrpick.sh' "an array that is a merge only when one of its additions is skipped"
script a3/arrtwo.sh <<'EOF'
args=(pr view 7)
if [ -n "$go" ]; then args=(pr merge 7); fi
gh "${args[@]}"
EOF
merges 'bash ./a3/arrtwo.sh' 'arrtwo.sh' "an array set twice, once to a merge,"
script a3/arrvar.sh <<'EOF'
note="after the merge"
args=(pr "$verb" 7)
gh "${args[@]}"
EOF
merges 'bash ./a3/arrvar.sh' 'arrvar.sh' "an array whose action is a variable"
script a3/arrslot.sh <<'EOF'
note="after the merge"
args=(pr view 7)
args[1]=$verb
gh "${args[@]}"
EOF
merges 'bash ./a3/arrslot.sh' 'arrslot.sh' "an array one of whose words is written by its place, which is not read,"
script a3/arrsub.sh <<'EOF'
note="after the merge"
args=(pr "$(cat verb)" 7)
gh "${args[@]}"
EOF
merges 'bash ./a3/arrsub.sh' 'arrsub.sh' "an array holding a substitution, which is not read,"
script a3/arrnone.sh <<'EOF'
note="after the merge"
gh "${args[@]}"
EOF
merges 'bash ./a3/arrnone.sh' 'arrnone.sh' "an array the script never sets"
script a3/arrspace.sh <<'EOF'
args=(-R "acme/widget x" pr merge 7)
gh "${args[@]}"
EOF
merges 'bash ./a3/arrspace.sh' 'arrspace.sh' "an array with a word holding a blank in front of the merge"
script a3/arrmany.sh <<'EOF'
note="after the merge"
args=(pr view)
args+=(a)
args+=(b)
args+=(c)
args+=(d)
args+=(e)
gh "${args[@]}"
EOF
merges 'bash ./a3/arrmany.sh' 'arrmany.sh' "an array with more additions than are read"
# An array whose endpoint is a variable: read with each value the script gives the name, and left
# unread, so refused, where the value is a word the script is run with.
script a3/apiset.sh <<'EOF'
endpoint=repos/acme/widget/pulls/7/merge
args=(api -X PUT "$endpoint")
gh "${args[@]}"
EOF
merges 'bash ./a3/apiset.sh' 'apiset.sh' "an array whose endpoint is a variable the script sets to a merge's address"
script a3/apiview.sh <<'EOF'
note="after the merge"
endpoint=repos/acme/widget/pulls/7
args=(api "$endpoint")
gh "${args[@]}"
EOF
nomerge 'bash ./a3/apiview.sh' "an array whose endpoint is a variable the script sets to a pull request's address"
script a3/apiarg.sh <<'EOF'
note="after the merge"
endpoint="$1"
args=(api -X PUT "$endpoint")
gh "${args[@]}"
EOF
merges 'bash ./a3/apiarg.sh repos/acme/widget/pulls/7/merge' 'apiarg.sh' "an array whose endpoint is the script's first word, run with a merge's address,"
script a3/apipos.sh <<'EOF'
note="after the merge"
gh api -X PUT "$1"
EOF
merges 'bash ./a3/apipos.sh repos/acme/widget/pulls/7/merge' 'apipos.sh' "a gh api call whose endpoint is the script's first word, run with a merge's address,"
# A numbered word is filled in only where the shell fills one in: inside single quotes it is the
# inner shell's own word, never the function's.
script a3/quoted.sh <<'EOF'
run() { sh -c '$1 -R acme/widget' sh "$2" merge; }
run "gh pr merge 7" git
EOF
nomerge 'bash ./a3/quoted.sh' "a numbered word inside single quotes, in a function called with a merge's words,"
# A line holding a substitution stands as written, and the command inside it is a line of its
# own, filled in there.
script a3/apisub.sh <<'EOF'
note="after the merge"
out="$(gh api -X PUT "$1")"
EOF
merges 'bash ./a3/apisub.sh repos/acme/widget/pulls/7/merge' 'apisub.sh' "a gh api call inside a substitution whose endpoint is the script's first word, run with a merge's address,"
# A function holding a long program in a quoted word, called with many different words: the lines
# kept of the script do not grow with the calls. Each copy of the program would be one more long
# line for every reading.
{
  printf 'note="after the merge"\nread_it() {\n  out="$(printf %%s "$1" | python3 -c \x27\n'
  k=0; while [ "$k" -lt 120 ]; do printf 'print("line %s of a program that names a merge")\n' "$k"; k=$((k + 1)); done
  printf '\x27 "$2")"\n}\n'
  k=0; while [ "$k" -lt 12 ]; do printf 'read_it word%s other%s\n' "$k" "$k"; k=$((k + 1)); done
} | script a3/longsub.sh
kept_sizes="$WORK/kept-sizes"
: > "$kept_sizes"
( mt__is_pr_merge_read() { printf '%s\n' "${#1}" >> "$kept_sizes"; return 1; }
  mt__runs_wrapper() { return 1; }
  mt__unread_route_walk() { return 1; }
  mt_is_pr_merge 'bash ./a3/longsub.sh' "$REPO" ) >/dev/null 2>&1
kept_most="$(sort -n "$kept_sizes" | tail -1)"
long_size="$(wc -c < "$REPO/a3/longsub.sh" | tr -d ' ')"
if [ "${kept_most:-0}" -ge 5000 ]; then pass
else fail "control: the longest text kept of a script holding a program of over 5000 characters was ${kept_most:-none}, so the row below measures nothing"; fi
if [ "${kept_most:-0}" -le $((long_size * 3)) ]; then pass
else fail "the lines kept of a $long_size character script whose function is called 12 times came to $kept_most characters: the program was kept once for each call"; fi
nomerge 'bash ./a3/longsub.sh' "a function holding a long program in a substitution, called with words that name no merge,"

echo "merge-script-route: what is not a shell script (#3772)"

script tool.py <<'EOF'
#!/usr/bin/env python3
import subprocess
subprocess.run(["gh", "pr", "merge", "7"])
EOF
nomerge './tool.py' "a python program run by its path, which no shell reads"
nomerge 'python3 tool.py' "a python program handed to python"

echo "merge-script-route: the installed merge helper, and what only looks like it (#3772)"

HELPER="$HOOK_DIR/lib/merge-when-ready.sh"
# The premise of the exemption, asserted: the helper's own text, in a file that is not the helper,
# is refused. A reading that passed it would make every row about the exemption prove nothing (L248).
python3 "$HOOK_DIR/lib/install-hook-libs.py" "$HOOK_DIR/lib" "$WORK/elsewhere" merge-when-ready.sh >/dev/null \
  || fail "could not install a second copy of the merge helper into $WORK/elsewhere"
cp "$WORK/elsewhere/merge-when-ready.sh" "$WORK/elsewhere/copy-of-helper.sh"
merges "bash $WORK/elsewhere/copy-of-helper.sh 7 --repo acme/widget" 'copy-of-helper.sh' "control: the helper's text under another name"
nomerge "bash $HELPER 7 --repo acme/widget --squash" "the installed merge helper"
nomerge "bash $HOOK_DIR/lib/../lib/merge-when-ready.sh 7" "the installed merge helper by a longer path"
# The spelling a session uses, ~/.claude/hooks/lib, in a home the suite owns that holds the hooks
# under test. The control shows a path under the home is read at all: an unread one passes too.
mkdir -p "$WORK/userhome/.claude"
ln -s "$HOOK_DIR" "$WORK/userhome/.claude/hooks"
printf 'gh pr merge "$1" --squash\n' > "$WORK/userhome/land.sh"
HOME="$WORK/userhome" merges 'bash ~/land.sh 7' 'land.sh' "control: a merging script named from the home folder"
HOME="$WORK/userhome" nomerge 'bash ~/.claude/hooks/lib/merge-when-ready.sh 7 --repo acme/widget --squash' "the installed merge helper named from the home folder"
ln -s "$HELPER" "$WORK/elsewhere/link-to-helper.sh"
nomerge "bash $WORK/elsewhere/link-to-helper.sh 7" "a link to the installed merge helper, which is the same file"
# The same name anywhere else is not the helper, whatever it holds.
merges "bash $WORK/elsewhere/merge-when-ready.sh 7 --repo acme/widget" 'merge-when-ready.sh' "a copy of the helper, under its own name, in another folder"
mkdir -p "$REPO/lib"
script lib/merge-when-ready.sh <<'EOF'
gh pr merge "$1" --squash --admin
EOF
merges 'bash lib/merge-when-ready.sh 7' 'merge-when-ready.sh' "a script named like the helper in a repository"
merges 'bash ./lib/merge-when-ready.sh 7' 'merge-when-ready.sh' "the same script by another spelling of its path"
# A script that runs the helper is running the one merge that asks every gate itself.
script via-helper.sh <<EOF
echo landing
bash "$HELPER" 7 --repo acme/widget --squash
EOF
nomerge './via-helper.sh' "a script that runs the installed merge helper"
script via-lookalike.sh <<EOF
bash "$WORK/elsewhere/merge-when-ready.sh" 7 --repo acme/widget
EOF
merges './via-lookalike.sh' 'merge-when-ready.sh' "a script that runs a copy of the helper"

echo "merge-script-route: a repository's own merge tool keeps its own reading (#3772)"

script scripts/merge-when-green.sh <<'EOF'
gh pr merge "$1" --squash
EOF
tool_cmd='./scripts/merge-when-green.sh 7'
if ! mt_runs_merge "$tool_cmd" "$REPO"; then fail "the repository's merge tool is no longer a merge: $tool_cmd"
elif mt_api_merge_untold "$tool_cmd"; then fail "the repository's merge tool is refused as a script ($MT_API_WHY): $tool_cmd"
else pass; fi
# Beside it, another script that merges is still read.
merges './scripts/merge-when-green.sh 7; ./ship.sh' 'ship.sh' "a merging script beside the repository's merge tool"

echo "merge-script-route: a file named like a merge tool is not the tool (#3772)"

# The tool is the file at its declared path beneath a repository's root, and it keeps the tool's
# reading only in a command that reading takes for the tool's merge. Any other file of its name,
# and the tool run any other way, is read as any script is. In a repository of their own, so the
# tool they stand at the path of is not one the rows on $REPO are asked to use.
REPO2="$WORK/repo2"
mkdir -p "$REPO2/.git" "$REPO2/tools" "$REPO2/scripts" "$WORK/elsewhere/tools" "$WORK/elsewhere/link"
printf 'gh pr merge "$1" --squash\n' > "$REPO2/wait_for_checks.py"
for f in "$REPO2/tools/wait_for_checks.py" "$REPO2/scripts/merge-when-green.sh" \
  "$WORK/elsewhere/merge-when-green.sh" "$WORK/elsewhere/tools/wait_for_checks.py"; do
  cp "$REPO2/wait_for_checks.py" "$f"
done
chmod +x "$REPO2/wait_for_checks.py" "$REPO2/tools/wait_for_checks.py" "$REPO2/scripts/merge-when-green.sh"
ln -s "$REPO2/scripts/merge-when-green.sh" "$WORK/elsewhere/link/merge-when-green.sh"
ln -s "$REPO2/scripts/merge-when-green.sh" "$WORK/elsewhere/land-tool.sh"
kept() {  # $1 = command, $2 = what ; a merge by the tool's reading, and no script that merges
  if ! mt_runs_merge "$1" "$REPO2"; then fail "$2 is no longer a merge: $1"
  elif mt_api_merge_untold "$1"; then fail "$2 is refused as a script ($MT_API_WHY): $1"
  else pass; fi
}
merges 'bash ./wait_for_checks.py' 'wait_for_checks.py' "a shell script named like a merge tool, away from the tool's declared path," "$REPO2"
merges 'bash ./wait_for_checks.py 7 --merge' 'wait_for_checks.py' "the same script with the tool's own flag" "$REPO2"
merges './tools/wait_for_checks.py 7' 'wait_for_checks.py' "a shell script at a tool's declared path, run without the flag the tool merges by," "$REPO2"
merges 'bash tools/wait_for_checks.py 7' 'wait_for_checks.py' "the same script handed to bash without the flag" "$REPO2"
kept 'bash tools/wait_for_checks.py 7 --merge' "the file at a tool's declared path, run with the tool's flag,"
kept './scripts/merge-when-green.sh 7' "a tool that merges whenever it runs, at its declared path,"
kept 'env CI=1 ./scripts/merge-when-green.sh 7' "the tool behind env"
kept "bash $REPO2/scripts/merge-when-green.sh 7" "the tool by its full path"
kept "bash $WORK/elsewhere/link/merge-when-green.sh 7" "a link to the tool under the tool's name, which is the same file,"
merges "bash $WORK/elsewhere/land-tool.sh 7" 'land-tool.sh' "a link to the tool under a name the tool's reading does not know" "$REPO2"
merges 'source ./scripts/merge-when-green.sh 7' 'merge-when-green.sh' "a tool sourced, which the tool's reading does not take for its merge," "$REPO2"
merges 'bash -x ./scripts/merge-when-green.sh 7' 'merge-when-green.sh' "a tool behind a shell's flag, which the tool's reading does not take for its merge," "$REPO2"
merges './scripts/merge-when-green.sh 7; source ./scripts/merge-when-green.sh 8' 'merge-when-green.sh' "a tool run as its merge and then sourced" "$REPO2"
merges "bash $WORK/elsewhere/merge-when-green.sh 7" 'merge-when-green.sh' "a copy of a tool away from its declared path" "$REPO2"
merges "bash $WORK/elsewhere/tools/wait_for_checks.py 7 --merge" 'wait_for_checks.py' "a file at a tool's path beneath a folder that is no repository" "$REPO2"
# A script that runs a merge tool as the tool's merge is refused as a script that merges.
printf '%s\n' '#!/usr/bin/env bash' './scripts/merge-when-green.sh "$1"' > "$REPO2/runs-tool.sh"
printf '%s\n' '#!/usr/bin/env bash' 'bash tools/wait_for_checks.py "$1" --merge' > "$REPO2/runs-flagged.sh"
chmod +x "$REPO2/runs-tool.sh" "$REPO2/runs-flagged.sh"
merges './runs-tool.sh 7' 'script file' "a merge tool run as its merge by a script the command runs" "$REPO2"
merges 'bash ./runs-flagged.sh 7' 'script file' "a merge tool run with its own flag by a script the command runs" "$REPO2"
# The tool keeps its own reading only as the command's own run of it. A script that runs the tool
# in the very words the command does has the tool's file read as a script beneath it, and the
# sentence names that file.
printf '%s\n' '#!/usr/bin/env bash' './scripts/merge-when-green.sh 7' > "$REPO2/runs-same.sh"
printf '%s\n' '#!/usr/bin/env bash' 'bash tools/wait_for_checks.py 7 --merge' > "$REPO2/flagged-same.sh"
chmod +x "$REPO2/runs-same.sh" "$REPO2/flagged-same.sh"
merges './scripts/merge-when-green.sh 7; ./runs-same.sh' 'scripts/merge-when-green.sh, which merges' "a merge tool run by the command and, in the same words, by a script the command runs" "$REPO2"
merges 'bash tools/wait_for_checks.py 7 --merge; bash ./flagged-same.sh' 'tools/wait_for_checks.py, which merges' "a flagged merge tool run by the command and, in the same words, by a script the command runs" "$REPO2"

echo "merge-script-route: other ways of running a script file (#3772)"

# A shell fed the file on its input, a shell handed the file with its input redirected, and a name
# written as a pattern are read as the file run by its path is.
merges 'bash < ./ship.sh' 'ship.sh' "a script fed to bash on its input"
merges 'bash -s < ship.sh' 'ship.sh' "a script fed to bash -s on its input"
merges 'sh -x <./ship.sh' 'ship.sh' "a script fed to sh behind a flag, the file against the sign,"
merges 'echo start && sudo bash 0< ./ship.sh' 'ship.sh' "a script fed to a shell behind sudo, after another command,"
merges 'bash ./ship.sh < /dev/null' 'ship.sh' "a script handed to bash with its input redirected"
merges 'bash ./ship.sh <<< yes' 'ship.sh' "a script handed to bash with a here string for its input"
merges './outer.sh < /dev/null' 'ship.sh' "a script that runs the merging script, its input redirected,"
merges 'bash ./shi?.sh' 'ship.sh' "a script named by a pattern"
merges 'bash ./[s]hip.sh' 'ship.sh' "a script named by a pattern in brackets"
merges 'source ./sh*p.sh' 'ship.sh' "a script sourced by a pattern"
merges 'bash scripts/../shi?.sh' 'ship.sh' "a pattern beneath a folder"
merges 'rtk proxy ./ship.sh' 'ship.sh' "a script run through rtk proxy"
# rtk's err, test and summary hand their words, joined by blanks, to sh, and its proxy cuts a first
# word that holds blanks into the command's words (rtk 0.31.0, run on echo): each is read as the
# command line it runs.
merges 'rtk err ./ship.sh' 'ship.sh' "a script run through rtk err"
merges 'rtk test ./ship.sh' 'ship.sh' "a script run through rtk test"
merges 'rtk summary ./ship.sh' 'ship.sh' "a script run through rtk summary"
merges 'rtk -v --skip-env err -u bash ./ship.sh' 'ship.sh' "a script run through rtk err with rtk's own options around it"
merges "rtk test 'echo start; bash ./ship.sh'" 'ship.sh' "a script in the one string rtk test hands sh"
merges "rtk proxy 'bash ./ship.sh'" 'ship.sh' "a script in the one word rtk proxy cuts into a command"
merges 'sudo rtk summary ./outer.sh' 'ship.sh' "a script that runs the merging script, through rtk summary behind sudo,"
if mt_is_pr_merge 'rtk err gh pr merge 7 --squash' "$REPO" && mt_runs_merge "rtk test 'gh pr merge 7 --squash'" "$REPO"; then pass
else fail "gh pr merge handed to sh by rtk err or rtk test was not read as a merge"; fi
nomerge 'rtk err ./plain.sh' "a script that merges nothing, run through rtk err,"
nomerge 'rtk summary echo ./ship.sh' "a merging script only named to echo through rtk summary"
nomerge 'err ./ship.sh' "a program named err, with no rtk in front, handed the merging script's name"
nomerge 'test -x ./ship.sh' "the shell's own test, with no rtk in front, asked about the merging script"
nomerge 'rtk -vv --skip-env -u proxy ./plain.sh' "rtk's own options, each one read, in front of a script that merges nothing"
# An option of rtk's the reading does not know could take the next word as its value, and then
# which word rtk runs is not what is read: in front of a script or a push the command is refused
# as one that cannot be read, whatever the script holds.
rtk_unread() {  # $1 = command, $2 = what
  if ! mt_is_pr_merge "$1" "$REPO"; then fail "$2: mt_is_pr_merge did not refuse it: $1"; return; fi
  if ! mt_api_merge_untold "$1"; then fail "$2: mt_api_merge_untold let it through: $1"; return; fi
  if ! holds "$MT_API_WHY" "an option of rtk's"; then fail "$2: the sentence does not name rtk's option: $MT_API_WHY"; return; fi
  if sent_on "$1"; then pass; else fail "$2: the first filter drops it, so no gate would read it: $1"; fi
}
rtk_unread 'rtk --config x proxy ./ship.sh' "an option rtk does not have, with a word after it, in front of rtk proxy and a script"
rtk_unread 'rtk err --config x ./ship.sh' "an option rtk err does not have in front of a script"
rtk_unread 'rtk --config x ./plain.sh' "an option rtk does not have in front of a script that merges nothing"
rtk_unread 'echo start && sudo -u bob rtk -q test bash ./plain.sh' "a letter rtk does not have, behind sudo and after another command,"
nomerge 'rtk --config x ls' "an option rtk does not have in front of no script and no push"
nomerge 'grep -n rtk --include=*.sh ./ship.sh' "the word rtk as another command's argument, with an option after it,"
nomerge 'bash < ./plain.sh' "a script that merges nothing, fed to bash on its input,"
nomerge 'bash ./plain.sh < /dev/null' "a script that merges nothing, its input redirected,"
nomerge 'bash ./plai?.sh' "a script that merges nothing, named by a pattern,"
nomerge 'bash ./nosuch*.sh' "a pattern that names no file"
nomerge 'bash < /dev/null' "a shell fed nothing"
nomerge 'cat < ./ship.sh' "a merging script only read on a command's input"
nomerge 'wc -l ./shi?.sh' "a merging script only named by a pattern"

# What a shell runs cannot be read where its commands come down a pipe, from a here document or
# out of a substitution, or are files named only as it runs. Such a command is refused whatever it
# would run, with the way to write it so it can be read.
merges 'cat ./ship.sh | bash' 'on its input' "a script piped into bash"
merges 'cat ./plain.sh | bash' 'on its input' "a script that merges nothing piped into bash, which cannot be told from one that does,"
merges 'cat ./ship.sh | sh -s' 'on its input' "a script piped into sh -s"
merges $'bash <<\'EOF\'\necho building\nEOF' 'on its input' "a shell fed a here document"
merges 'bash <(cat ship.sh)' 'on its input' "a shell handed a process substitution"
merges 'ls ship.sh | xargs bash' 'on its input' "a shell run by xargs on the names it is fed"
merges 'ls ship.sh | xargs -I{} bash {}' 'xargs' "a shell run by xargs on a name it fills in"
merges 'source <(cat ship.sh)' 'substitution' "a process substitution sourced"
merges 'eval "$(cat ./ship.sh)"' 'substitution' "a file's text handed to eval"
merges 'bash -c "$(cat ./ship.sh)"' 'substitution' "a file's text handed to bash -c"
merges 'sh -c "$(< ship.sh)"' 'substitution' "a file's text read by the shell and handed to sh -c"
merges 'find . -name ship.sh -exec bash {} \;' 'find' "a shell run by find on each file it finds"
nomerge 'eval "$(ssh-agent -s)"' "a program's output handed to eval"
nomerge 'bash -c "$CMD"' "a variable handed to bash -c"
nomerge "find . -name '*.txt' -exec grep -l building {} +" "a find that runs no shell"
nomerge "find . -name '*.sh' -exec sh -c 'wc -l \"\$1\"' _ {} \\;" "a find that hands a shell a string that can be read"
nomerge 'ls | xargs rm -f' "an xargs that runs no shell"
nomerge "ls | xargs sh -c 'echo \"\$0\"'" "an xargs that hands a shell a string that can be read"
nomerge 'echo hi | bash -c cat' "a pipe into a shell handed a string"
# ssh is a program no gate reads, and the shell it is handed runs the file's merge on the other
# machine: refused by name (claude-config#5432).
merges 'ssh host bash < ./ship.sh' "handed to ssh" "a shell on another machine, handed a script that merges on its input"
nomerge 'cat ./ship.sh | grep bash' "a pipe into a command that only names a shell"

# Scripts are read five deep. A script file run beneath that is not read, so the command is
# refused whatever that file holds.
k=1
while [ "$k" -le 5 ]; do
  printf './d%s.sh\n' "$((k + 1))" > "$REPO/d$k.sh"; printf './q%s.sh\n' "$((k + 1))" > "$REPO/q$k.sh"
  chmod +x "$REPO/d$k.sh" "$REPO/q$k.sh"
  k=$((k + 1))
done
script d6.sh <<'EOF'
gh pr merge 7 --squash
EOF
script q6.sh <<'EOF'
echo building
EOF
merges './d2.sh' 'd6.sh' "a merge five scripts deep"
merges './d1.sh' 'deep' "a merge six scripts deep"
merges './q1.sh' 'deep' "a script six deep that merges nothing, which is not read either,"
nomerge './q2.sh' "a script five deep that merges nothing"

# The limits README states, held here so a change to one is seen: a script run by make or npm, a
# script on PATH named with no folder, and a file the command copies into place before it runs
# it are not read.
script land <<'EOF'
gh pr merge 7 --squash
EOF
printf 'land:\n\t./ship.sh\n' > "$REPO/Makefile"
printf '{"scripts":{"land":"./ship.sh"}}\n' > "$REPO/package.json"
nomerge 'make land' "a make target that runs the merging script, which is not read,"
nomerge 'npm run land' "an npm script that runs the merging script, which is not read,"
if ( PATH="$REPO:$PATH"; mt_is_pr_merge 'land 7' "$REPO" || mt_runs_merge 'land 7' "$REPO" ); then
  fail "a merging script on PATH named with no folder is read now: README says it is not"
else pass; fi
nomerge 'cp ./ship.sh ./fresh.sh && bash ./fresh.sh' "a script the command copies into place and then runs, which is not read,"
# A file the command writes and then runs (claude-config#4507): read where the text is written in
# the command, and refused unread where it is made as the command runs.
if mt_is_pr_merge "echo 'gh pr merge 7 --squash' > ./fresh.sh && bash ./fresh.sh" "$REPO"; then pass
else fail "#4507 a script the command writes with echo and then runs is not read as the merge it runs"; fi
nomerge "echo 'echo building' > ./fresh.sh && bash ./fresh.sh" "#4507 a script that merges nothing, written with echo and then run,"
merges "printf 'gh pr %s 7\\n' merge > ./fresh.sh && bash ./fresh.sh" 'writes itself' "#4507 a script written from a printf format and then run"
merges "sed -e 's/^#//' ./plain.sh > ./fresh.sh; bash ./fresh.sh" 'writes itself' "#4507 a script sed writes and bash then runs, which cannot be told from one that merges,"
merges "sed -e 's/^#//' ./plain.sh > ./fresh.sh; source ./fresh.sh" 'writes itself' "#4507 a script sed writes and the command then sources"
merges "sed -e 's/^#//' ./plain.sh > ./fresh.sh; bash < ./fresh.sh" 'writes itself' "#4507 a script sed writes, fed to bash on its input"
merges "cat ./plain.sh ./plain.sh > ./fresh.sh; builtin command bash ./fresh.sh" 'writes itself' "#4507 a script cat copies together, run by a shell behind builtin"
nomerge "sed -e 's/^#//' ./plain.sh > ./fresh.sh && bash -n ./fresh.sh" "#4507 a script sed writes that is only checked, never run,"
nomerge "sed -e 's/^#//' ./plain.sh > ./notes.txt; bash ./plain.sh" "#4507 a file sed writes beside a script on disk that merges nothing"
nomerge "sed -e 's/^#//' ./plain.sh > ./fresh.sh; cat ./fresh.sh" "#4507 a file sed writes that no shell runs"
# And one more: the refusal of a shell fed down a pipe is of the command as typed. The same line
# inside a script file is not refused, and what it runs is not read.
script pipes.sh <<'EOF'
cat ./ship.sh | bash
eval "$(cat ./ship.sh)"
EOF
nomerge './pipes.sh' "a script that pipes the merging script into a shell, which is not read,"
merges 'eval "$(cat land)"' 'substitution' "a file's text handed to eval, in a command that names no shell and no folder,"

echo "merge-script-route: with nothing able to read the command (#3772)"

# With no python3 nothing can cut the command or the script into commands, so the script a command
# runs is judged by its words: one that names a merge is refused, which may be more scripts than
# merge. The file is found behind a shell's options, fed with `<` or named by a pattern. It is
# fewer than the full reading where the words name no file, a shell fed down a pipe or from a
# substitution, which rows below hold as passed.
NOPY="$WORK/nopy"; mkdir -p "$NOPY"
for t in bash sh git grep sed awk tr cat cut head wc dirname basename env uname mkdir mv rm; do
  p="$(command -v "$t" 2>/dev/null)"; [ -n "$p" ] && ln -s "$p" "$NOPY/$t" 2>/dev/null
done
if PATH="$NOPY" "$NOPY/bash" -c 'command -v python3 >/dev/null 2>&1'; then
  fail "the bare directory still reaches a python3, so nothing here measures its absence"
else pass; fi
nopy_answer() {  # $1 = command ; prints "untold <the sentence>" or "passed"
  PATH="$NOPY" "$NOPY/bash" -c '. "$1"
    if mt_is_pr_merge "$2" "$3" && mt_runs_merge "$2" "$3" && mt_api_merge_untold "$2" && [ "$MT_API_ROUTE" = untold ]; then
      printf "untold %s" "$MT_API_WHY"
    else printf passed; fi' _ "$HOOK_DIR/lib/merge-target.sh" "$1" "$REPO" 2>&1
}
for c in 'bash ./ship.sh' './ship.sh' 'echo start && source ./ship.sh' "bash $REPO/var.sh" 'env CI=1 ./curl.sh' 'coproc ./ship.sh' 'coproc bash ./ship.sh'; do
  out="$(nopy_answer "$c")"
  case "$out" in
    "untold "*"script file"*) pass ;;
    *) fail "with no python3, a script that merges was not refused: $c: $out" ;;
  esac
done
# rtk's err, test and summary are passed over there as its proxy is, and an option of rtk's the
# reading does not know is refused in front of a script as it is with python3.
for c in 'rtk err ./ship.sh' 'rtk -v test ./ship.sh' 'rtk summary bash ./ship.sh'; do
  out="$(nopy_answer "$c")"
  case "$out" in
    "untold "*"script file"*) pass ;;
    *) fail "with no python3, a merging script run through rtk err, test or summary was not refused: $c: $out" ;;
  esac
done
for c in 'rtk --config x proxy ./ship.sh' 'rtk err --config x ./plain.sh'; do
  out="$(nopy_answer "$c")"
  case "$out" in
    "untold "*"an option of rtk's"*) pass ;;
    *) fail "with no python3, an option rtk does not have in front of a script was not refused: $c: $out" ;;
  esac
done
# A script fed to a shell on its input, and one named by a pattern, are read there as well.
for c in 'bash < ./ship.sh' 'sh -x <./ship.sh' 'bash ./shi?.sh' 'source ./sh*p.sh'; do
  out="$(nopy_answer "$c")"
  case "$out" in
    "untold "*"script file"*) pass ;;
    *) fail "with no python3, a merging script fed to a shell or named by a pattern was not refused: $c: $out" ;;
  esac
done
# A shell whose commands come down a pipe or out of a substitution names no file in its first
# words. With no python3 the file is found by its name standing in the command, and the refusal
# says so (#5347).
BY_NAME='The file was found by its name standing in the command: python3 is not on PATH'
for c in 'cat ./ship.sh | bash' 'eval "$(cat ./ship.sh)"'; do
  out="$(nopy_answer "$c")"
  case "$out" in
    "untold "*"script file"*"ship.sh, which merges a pull request"*"$BY_NAME"*) pass ;;
    *) fail "with no python3, a merging script fed to a shell down a pipe or from a substitution was not refused by its name: $c: $out" ;;
  esac
done
# Which word in front of a file runs it is a list with no end, so there a command that only names
# an executable script that merges is refused beside one that runs it, in the same sentence. A
# file that is not executable, named with no shell beside it, is no file the command could run.
for c in 'ls ./ship.sh' 'test -x ./ship.sh'; do
  out="$(nopy_answer "$c")"
  case "$out" in
    "untold "*"script file"*"ship.sh, which merges a pull request"*"$BY_NAME"*) pass ;;
    *) fail "with no python3, a command naming an executable script that merges was not refused by the file's name: $c: $out" ;;
  esac
done
printf 'gh pr merge 7 --squash\n' > "$REPO/list.txt"
out="$(nopy_answer 'ls ./list.txt')"
if [ "$out" = passed ]; then pass; else fail "with no python3, a command naming a file that is not executable, with no shell beside it, was refused: $out"; fi
# The helper is the file beside the reader there too, never a file of its name.
out="$(nopy_answer "bash $WORK/elsewhere/merge-when-ready.sh 7 --repo acme/widget")"
case "$out" in "untold "*"script file"*) pass ;; *) fail "with no python3, a copy of the helper under its own name was passed: $out" ;; esac
# plain.sh names a merge in its echo, so the words alone refuse it: more, never fewer.
out="$(nopy_answer 'bash ./plain.sh')"
case "$out" in "untold "*"script file"*) pass ;; *) fail "with no python3, a script naming a merge was passed on its words: $out" ;; esac
script quiet.sh <<'EOF'
echo building
EOF
for c in 'bash ./quiet.sh' './quiet.sh' 'ls ./quiet.sh' "bash $HELPER 7 --repo acme/widget" \
  'rtk err ./quiet.sh' 'rtk summary bash ./quiet.sh' 'rtk --config x ls' 'test -x ./quiet.sh'; do
  out="$(nopy_answer "$c")"
  if [ "$out" = passed ]; then pass; else fail "with no python3, a command that runs no merging script was refused: $c: $out"; fi
done
for c in 'bash < ./quiet.sh' 'bash ./quie?.sh' 'bash ./nosuch*.sh'; do
  out="$(nopy_answer "$c")"
  if [ "$out" = passed ]; then pass; else fail "with no python3, a script that merges nothing, fed to a shell or named by a pattern, was refused: $c: $out"; fi
done
# A shell's option that takes a value stands with its value in front of the file, and a flag
# written with a plus is a flag: the file is found after them. The word after such an option is
# read as a file too, so a script standing where the value should be is refused as it was.
for c in 'bash -o errexit ./ship.sh' 'bash +o errexit ./ship.sh' 'bash -O extglob ./ship.sh' 'bash +O extglob ./ship.sh' \
  'bash --rcfile /dev/null ./ship.sh' 'bash --init-file /dev/null ./ship.sh' 'bash -eo pipefail ./ship.sh' \
  'bash -e -o nounset -o pipefail ./ship.sh' 'bash +x ./ship.sh' 'sh -o errexit ./ship.sh' 'env CI=1 bash -o errexit ./ship.sh' \
  'bash -n ./ship.sh' 'bash -o noexec ./ship.sh' 'bash -o ./ship.sh' 'bash --rcfile ./ship.sh ./quiet.sh'; do
  out="$(nopy_answer "$c")"
  case "$out" in
    "untold "*"script file"*) pass ;;
    *) fail "with no python3, a merging script run behind a shell's options was not refused: $c: $out" ;;
  esac
done
for c in 'bash -o errexit ./quiet.sh' 'bash +x ./quiet.sh' 'bash -O extglob ./quiet.sh' 'bash --rcfile /dev/null ./quiet.sh' \
  'bash -eo pipefail ./quiet.sh' 'bash -o errexit' 'bash -o'; do
  out="$(nopy_answer "$c")"
  if [ "$out" = passed ]; then pass; else fail "with no python3, a script that merges nothing, run behind a shell's options, was refused: $c: $out"; fi
done
# A path under the home is read there too, and the helper named from it is still the helper.
out="$(HOME="$WORK/userhome" nopy_answer 'bash ~/land.sh 7')"
case "$out" in "untold "*"script file"*) pass ;; *) fail "with no python3, a merging script named from the home folder was passed: $out" ;; esac
out="$(HOME="$WORK/userhome" nopy_answer 'bash ~/.claude/hooks/lib/merge-when-ready.sh 7 --repo acme/widget')"
if [ "$out" = passed ]; then pass; else fail "with no python3, the installed merge helper named from the home folder was refused: $out"; fi
# A merge tool is the file at its declared path there too, run as the tool's merge.
for c in "bash $REPO2/wait_for_checks.py" "bash $REPO2/tools/wait_for_checks.py 7" "source $REPO2/scripts/merge-when-green.sh 7" \
  "bash $WORK/elsewhere/merge-when-green.sh 7" "bash $WORK/elsewhere/tools/wait_for_checks.py 7 --merge"; do
  out="$(nopy_answer "$c")"
  case "$out" in
    "untold "*"script file"*) pass ;;
    *) fail "with no python3, a merging script named like a merge tool was passed: $c: $out" ;;
  esac
done
for c in "$REPO2/scripts/merge-when-green.sh 7" "bash $REPO2/tools/wait_for_checks.py 7 --merge"; do
  out="$(nopy_answer "$c")"
  if [ "$out" = passed ]; then pass; else fail "with no python3, a merge tool run as its merge was refused as a script: $c: $out"; fi
done

echo "merge-script-route: the first filter with python3 and jq missing (#3772)"

filter_says() {  # $1 = payload, $2 = a PATH to ask under, or nothing
  ( [ -z "${2:-}" ] || PATH="$2"
    . "$HOOK_DIR/lib/merge-first-words.sh"
    if mfw_may_merge "$1"; then printf yes; else printf no; fi )
}
quiet_payload='{"tool_name":"Bash","tool_input":{"command":"ls -la"}}'
out="$(filter_says "$quiet_payload")"
if [ "$out" = no ]; then pass; else fail "control: the filter sent on a payload that names no merge or push and runs no script: $out"; fi
out="$(filter_says '{"tool_name":"Bash","tool_input":{"command":"bash ./ship.sh"}}')"
if [ "$out" = yes ]; then pass; else fail "control: the filter dropped a script run: $out"; fi
# With python3 and jq missing, a payload naming no merge leaves, and one naming a merge is still
# sent on.
out="$(filter_says "$quiet_payload" "$NOPY")"
if [ "$out" = no ]; then pass; else fail "with no python3 or jq, the filter sent on a payload naming no merge: $out"; fi
out="$(filter_says '{"tool_name":"Bash","tool_input":{"command":"bash ./ship.sh"}}' "$NOPY")"
if [ "$out" = no ]; then pass; else fail "with no python3 or jq, the filter sent on a script run naming no merge: $out"; fi
out="$(filter_says '{"tool_name":"Bash","tool_input":{"command":"gh pr merge 7"}}' "$NOPY")"
if [ "$out" = yes ]; then pass; else fail "with no python3 or jq, the filter dropped a payload naming a merge: $out"; fi

echo "merge-script-route: every merge gate the hooks block registers (#3772)"

cat > "$WORK/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  *"/compare/"*) printf '%s\n' '{"status":"ahead","ahead_by":1,"behind_by":0}' ;;
  *"/actions/runs"*) printf '%s\n' '{"total_count":0,"workflow_runs":[]}' ;;
  *"pr view"*) printf '%s\n' '{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[{"name":"tests","conclusion":"FAILURE"}],"headRefOid":"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678"}' ;;
esac
EOF
chmod +x "$WORK/bin/gh"
export BRM_SLEEP=true BRM_READ_BUDGET_SECONDS=3600
json() { printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'; }
gate() {  # $1 = the gate's file, $2 = command ; prints its output, then a line with its exit code
  local out rc
  out="$(printf '{"tool_name":"Bash","tool_input":{"command":%s},"cwd":%s}' "$(json "$2")" "$(json "$REPO")" \
    | (cd "$REPO" && HOME="$WORK/userhome" PATH="$WORK/bin:$PATH" bash "$HOOK_DIR/$1" 2>&1))"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
gate_bare() {  # $1 = the gate's file, $2 = command, $3 = what the payload holds for cwd, or nothing
  local out rc
  out="$(printf '{"tool_name":"Bash","tool_input":{"command":%s}%s}' "$(json "$2")" "$3" \
    | (cd "$REPO" && HOME="$WORK/userhome" PATH="$WORK/bin:$PATH" bash "$HOOK_DIR/$1" 2>&1))"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
refused() { local re='"permissionDecision": *"deny"'; [[ "$1" =~ $re ]] || holds "$1" "exit=2"; }
mkdir -p "$WORK/userhome"

# Listed from the hooks block, never by hand (L96): every hook on Bash that asks the reader whether
# the command merges.
. "$HOOK_DIR/lib/settings-file.sh"
SETTINGS_FILE="$(hook_settings_file "$HOOK_DIR/..")"
. "$HOOK_DIR/lib/merge-gates.sh"
merge_gates="$(mg_gate_files "$SETTINGS_FILE" "$HOOK_DIR")"
case "$merge_gates" in *block-red-merge.sh*) pass ;; *) fail "control: the hooks block lists no block-red-merge.sh as a merge gate: [$merge_gates]" ;; esac
# The changelog gate asks for this Mac's dev update registry before it asks which pull request a
# merge names, and the scratch home holds none, so its refusal of a merge is the registry's. It is
# a refusal only a merge reaches, as the script that merges nothing shows on the row after.
as_merge() { refused "$1" && { holds "$1" "script file" || holds "$1" "dev update registry"; }; }
gate_count=0
while IFS= read -r h; do
  [ -n "$h" ] || continue
  gate_count=$((gate_count + 1))
  out="$(gate "$h" 'bash ./ship.sh')"
  if as_merge "$out"; then pass; else fail "$h let through a command that runs a merging script: $out"; fi
  out="$(gate "$h" './outer.sh')"
  if as_merge "$out"; then pass; else fail "$h let through a script that runs a merging script: $out"; fi
  out="$(gate "$h" 'bash ./plain.sh')"
  if refused "$out"; then fail "control: $h refused a script that merges nothing: $out"; else pass; fi
  out="$(gate "$h" "bash $HELPER 7 --repo acme/widget --squash")"
  if holds "$out" "script file"; then fail "$h refused the installed merge helper as a merging script: $out"; else pass; fi
  out="$(gate "$h" 'bash < ./ship.sh')"
  if as_merge "$out"; then pass; else fail "$h let through a merging script fed to bash on its input: $out"; fi
  out="$(gate "$h" 'bash ./shi?.sh')"
  if as_merge "$out"; then pass; else fail "$h let through a merging script named by a pattern: $out"; fi
  out="$(gate "$h" 'cat ./ship.sh | bash')"
  if as_merge "$out"; then pass; else fail "$h let through a script piped into bash: $out"; fi
  out="$(gate "$h" 'eval "$(cat ./ship.sh)"')"
  if as_merge "$out"; then pass; else fail "$h let through a file's text handed to eval: $out"; fi
  out="$(gate "$h" './d1.sh')"
  if as_merge "$out"; then pass; else fail "$h let through a merge six scripts deep: $out"; fi
  out="$(gate "$h" 'rtk proxy ./ship.sh')"
  if as_merge "$out"; then pass; else fail "$h let through a merging script run through rtk proxy: $out"; fi
  out="$(gate "$h" 'rtk proxy ./plain.sh')"
  if refused "$out"; then fail "control: $h refused a script that merges nothing, run through rtk proxy: $out"; else pass; fi
  for c in 'rtk err ./ship.sh' 'rtk test ./ship.sh' 'rtk summary ./ship.sh' "rtk -v err 'bash ./ship.sh'" "rtk proxy 'bash ./ship.sh'"; do
    out="$(gate "$h" "$c")"
    if as_merge "$out"; then pass; else fail "$h let through a merging script run through rtk: $c: $out"; fi
  done
  for c in 'rtk --config x proxy ./ship.sh' 'rtk summary --config x ./ship.sh'; do
    out="$(gate "$h" "$c")"
    if refused "$out" && { holds "$out" "an option of rtk's" || holds "$out" "dev update registry"; }; then pass
    else fail "$h let through a script behind an option rtk does not have: $c: $out"; fi
  done
  for c in 'rtk err ./plain.sh' 'rtk test ./plain.sh' 'rtk summary ./plain.sh' 'rtk --config x ls'; do
    out="$(gate "$h" "$c")"
    if refused "$out"; then fail "control: $h refused a command that runs no merging script through rtk: $c: $out"; else pass; fi
  done
  out="$(gate "$h" 'bash < ./plain.sh')"
  if refused "$out"; then fail "control: $h refused a script that merges nothing, fed to bash on its input: $out"; else pass; fi
  out="$(gate "$h" "bash $REPO2/wait_for_checks.py")"
  if as_merge "$out"; then pass; else fail "$h let through a merging script named like a merge tool: $out"; fi
  out="$(gate "$h" "$REPO2/tools/wait_for_checks.py 7")"
  if as_merge "$out"; then pass; else fail "$h let through a merging script at a merge tool's path, run without the tool's flag: $out"; fi
  # A payload that names no folder is read from the folder the gate runs in.
  out="$(gate_bare "$h" 'bash ./ship.sh' '')"
  if as_merge "$out"; then pass; else fail "$h let through a merging script when the payload held no cwd: $out"; fi
  out="$(gate_bare "$h" './outer.sh' ',"cwd":""')"
  if as_merge "$out"; then pass; else fail "$h let through a merging script when the payload's cwd was empty: $out"; fi
  out="$(gate_bare "$h" 'bash ./plain.sh' '')"
  if refused "$out"; then fail "control: $h refused a script that merges nothing when the payload held no cwd: $out"; else pass; fi
  # A merging script behind coproc, which starts its command beside the shell.
  for c in 'coproc ./ship.sh' 'coproc bash ./ship.sh' 'coproc P { ./ship.sh; }' 'time coproc ./ship.sh' 'coproc rtk err ./ship.sh' 'coproc source ./ship.sh'; do
    out="$(gate "$h" "$c")"
    if as_merge "$out"; then pass; else fail "$h let through a merging script behind coproc: $c: $out"; fi
  done
  out="$(gate "$h" 'coproc ./plain.sh')"
  if refused "$out"; then fail "control: $h refused a script that merges nothing behind coproc: $out"; else pass; fi
done <<< "$merge_gates"
if [ "$gate_count" -ge 2 ]; then pass; else fail "control: fewer than two merge gates were found to ask, so the rows above are about one gate: [$merge_gates]"; fi

echo "merge-script-route: a payload no gate can read as a call (#3772)"

# A payload the gate cannot read as a call is judged by its words, and the words of a script run or
# a push count as a merge's do: the merge such a command makes is named nowhere in it.
raw_gate() {  # $1 = the gate's file, $2 = the payload as sent ; prints its output, then a line with its exit code
  local out rc
  out="$(printf '%s' "$2" | (cd "$REPO" && HOME="$WORK/userhome" PATH="$WORK/bin:$PATH" bash "$HOOK_DIR/$1" 2>&1))"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
unread() { holds "$1" "exit=2" && holds "$1" "could not read its hook payload" && holds "$1" "$2"; }
silent_pass=$'\nexit=0'
# The question itself, asked of text the first filter never sends a whole gate: no gate row can
# show that text naming none of the three passes here.
if mt_unparsed_named 'this is not json: ls -la' '*merge*'; then fail "control: text naming no merge, push or script run was taken for one that does: $MT_UNPARSED_WHY"; else pass; fi
if mt_unparsed_named 'this is not json: bash ./ship.sh' '*merge*' && holds "$MT_UNPARSED_WHY" "script file"; then pass; else fail "text naming a shell was not taken for one that may run a script file: $MT_UNPARSED_WHY"; fi
if mt_unparsed_named 'this is not json: git push' '*merge*' && holds "$MT_UNPARSED_WHY" "names push"; then pass; else fail "text naming a push was not taken for one: $MT_UNPARSED_WHY"; fi
out="$( ( mt_unparsed_refuse 'this is not json: ls -la' demo-gate.sh - "a merge" '*merge*' ) 2>&1; printf '\nexit=%s\n' "$?")"
if [ "$out" = "$silent_pass" ]; then pass; else fail "control: a payload naming no merge, push or script run was not passed in silence by the refusal itself: $out"; fi
out="$( ( mt_unparsed_refuse 'this is not json: bash ./ship.sh' demo-gate.sh SKIP_DEMO "a merge" '*merge*' ) 2>&1; printf '\nexit=%s\n' "$?")"
if unread "$out" "script file" && holds "$out" "SKIP_DEMO=1 <the same command>"; then pass; else fail "the refusal of a payload that may run a script file did not name the gate's override: $out"; fi
# The reader sources lib/script-run-words.sh itself for a caller that has not, so the file arrives
# with it. With the file gone nothing says which text may run a script file, and text naming nothing
# is taken for text that may, in words naming the file. The copy is driven by a script beside it,
# run as a process of its own, so no path made at run time is sourced from here.
NOSRW="$WORK/nosrw"
if python3 "$HOOK_DIR/lib/install-hook-libs.py" "$HOOK_DIR/lib" "$NOSRW" merge-target.sh >/dev/null 2>&1 \
  && [ -f "$NOSRW/script-run-words.sh" ]; then pass
else fail "control: installing lib/merge-target.sh did not bring lib/script-run-words.sh, which the reader sources"; fi
printf '%s\n' '. "${BASH_SOURCE[0]%/*}/merge-target.sh"' \
  'mt_unparsed_named "$1" "*merge*"; printf "rc=%s why=%s\n" "$?" "$MT_UNPARSED_WHY"' > "$NOSRW/drive-nosrw.sh"
out="$(bash "$NOSRW/drive-nosrw.sh" 'this is not json: ls -la' 2>&1)"
if [ "$out" = "rc=1 why=" ]; then pass; else fail "control: a lone copy of the reader with every file it sources took text naming no merge, push or script run for one that does: $out"; fi
rm -f "$NOSRW/script-run-words.sh"
out="$(bash "$NOSRW/drive-nosrw.sh" 'this is not json: ls -la' 2>&1)"
if holds "$out" "rc=0" && holds "$out" "$NOSRW/script-run-words.sh" && holds "$out" "did not load"; then pass
else fail "with lib/script-run-words.sh missing beside a lone copy of the reader, text naming nothing was not taken for text that may run a script file, naming the file: $out"; fi

while IFS= read -r h; do
  [ -n "$h" ] || continue
  out="$(raw_gate "$h" 'this is not json: bash ./ship.sh')"
  if unread "$out" "script file"; then pass; else fail "$h did not refuse a payload that is not JSON and names a shell as one it could not read: $out"; fi
  out="$(raw_gate "$h" '{"tool_name":"Bash","tool_input":{"command":"./ship.sh"')"
  if unread "$out" "script file"; then pass; else fail "$h did not refuse a cut short payload that runs a script by its path as one it could not read: $out"; fi
  out="$(raw_gate "$h" '{"tool_name":"Bash","tool_input":{"command":["bash","./ship.sh"]}}')"
  if unread "$out" "script file"; then pass; else fail "$h did not refuse a command sent as a list of words that names a shell as one it could not read: $out"; fi
  out="$(raw_gate "$h" 'this is not json: git push origin HEAD:main')"
  if unread "$out" "names push"; then pass; else fail "$h did not refuse a payload that is not JSON and names a push as one it could not read: $out"; fi
  out="$(raw_gate "$h" 'this is not json: gh pr merge 7')"
  if unread "$out" "names merge"; then pass; else fail "control: $h did not refuse a payload that is not JSON and names a merge as one it could not read: $out"; fi
  out="$(raw_gate "$h" 'this is not json: ls -la')"
  if [ "$out" = "$silent_pass" ]; then pass; else fail "control: $h did not pass a payload that is not JSON and names no merge, push or script run in silence: $out"; fi
  out="$(raw_gate "$h" '{"tool_name":"Bash","tool_input":{"command":["ls","-la"]}}')"
  if [ "$out" = "$silent_pass" ]; then pass; else fail "control: $h did not pass a command sent as a list of words that names no merge, push or script run in silence: $out"; fi
done <<< "$merge_gates"
# The gate's override is read off the same words, so the refusal is never a dead end. It says its
# override was used, of a payload it would have refused unread, and names the rules left unchecked
# (claude-config#4867).
out="$(raw_gate block-red-merge.sh 'this is not json: ALLOW_RED_MERGE=1 bash ./ship.sh')"
if holds "$out" "exit=0" && holds "$out" "ALLOW_RED_MERGE=1 let this command through" && holds "$out" "merge-line/"; then pass; else fail "block-red-merge.sh did not say its override let through a payload it could not read that names a shell: $out"; fi
out="$(raw_gate block-red-merge.sh 'this is not json: ALLOW_RED_MERGE=1 ls -la')"
if [ "$out" = "$silent_pass" ]; then pass; else fail "control: block-red-merge.sh did not pass in silence a payload it could not read that holds its override and names no merge, push or script run: $out"; fi
# The changelog gate says its override was used, of a payload it would have refused unread.
out="$(raw_gate require-changelog-tag.sh 'this is not json: ALLOW_UNTAGGED_MERGE=1 bash ./ship.sh')"
if holds "$out" "exit=0" && holds "$out" "ALLOW_UNTAGGED_MERGE=1 let this command through"; then pass; else fail "require-changelog-tag.sh did not say its override let through a payload it could not read that names a shell: $out"; fi
out="$(raw_gate require-changelog-tag.sh 'this is not json: ALLOW_UNTAGGED_MERGE=1 ls -la')"
if [ "$out" = "$silent_pass" ]; then pass; else fail "control: require-changelog-tag.sh did not pass in silence a payload it could not read that holds its override and names no merge, push or script run: $out"; fi


echo "merge-script-route: every merge gate with a library of the first filter missing (#3772)"

# A gate that cannot load the first filter, or the library beneath it, refuses a command naming a
# merge with exit 2 and names the file, and still reads every other command in full. Each gate runs
# from a copy of the hooks with one library taken away, in a folder whose name holds neither
# library's name, so a message names the file only by saying it.
lost_gate() {  # $1 = the copy's folder, $2 = the gate's file, $3 = command, $4 = a PATH to run under, or nothing, $5 = the tool, Bash when not given
  local out rc
  out="$(printf '{"tool_name":%s,"tool_input":{"command":%s},"cwd":%s}' "$(json "${5:-Bash}")" "$(json "$3")" "$(json "$REPO")" \
    | (cd "$REPO" && HOME="$WORK/userhome" PATH="${4:-$WORK/bin:$PATH}" bash "$1/$2" 2>&1))"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
names_filter() { holds "$1" "exit=2" && holds "$1" "lib/merge-first-words.sh"; }
lost_n=0
for lost in merge-first-words.sh script-run-words.sh; do
  lost_n=$((lost_n + 1))
  T="$WORK/lost$lost_n"
  mkdir -p "$T"
  cp -RL "$HOOK_DIR/lib" "$T/lib"
  rm -f "$T/lib/$lost"
  while IFS= read -r h; do
    [ -n "$h" ] || continue
    cp "$HOOK_DIR/$h" "$T/$h"
    out="$(lost_gate "$T" "$h" 'gh pr merge 7 --squash')"
    if names_filter "$out"; then pass; else fail "$h with lib/$lost missing did not refuse a merge with exit 2, naming lib/merge-first-words.sh: $out"; fi
    out="$(lost_gate "$T" "$h" 'ls -la')"
    if [ "$out" = "$silent_pass" ]; then pass; else fail "$h with lib/$lost missing did not pass a command that names no merge in silence: $out"; fi
    out="$(lost_gate "$T" "$h" 'bash ./ship.sh')"
    if as_merge "$out"; then pass; else fail "$h with lib/$lost missing let through a command that runs a merging script: $out"; fi
    out="$(lost_gate "$T" "$h" 'bash ./plain.sh')"
    if refused "$out"; then fail "control: $h with lib/$lost missing refused a script that merges nothing: $out"; else pass; fi
    # With python3 and jq missing as well, a command naming no merge leaves as the filter would
    # have had it leave, and a merge is still refused for the library.
    out="$(lost_gate "$T" "$h" 'ls -la' "$NOPY")"
    if [ "$out" = "$silent_pass" ]; then pass; else fail "$h with lib/$lost, python3 and jq missing did not pass a command that names no merge in silence: $out"; fi
    out="$(lost_gate "$T" "$h" 'gh pr merge 7 --squash' "$NOPY")"
    if names_filter "$out"; then pass; else fail "$h with lib/$lost, python3 and jq missing did not refuse a merge with exit 2, naming lib/merge-first-words.sh: $out"; fi
  done <<< "$merge_gates"
  # The lessons review's gate also judges a command naming its records, before it asks about a merge.
  out="$(lost_gate "$T" pr-review-gate.sh 'cat x/helper-key')"
  if names_filter "$out"; then pass; else fail "pr-review-gate.sh with lib/$lost missing did not refuse a command naming a record with exit 2, naming lib/merge-first-words.sh: $out"; fi
done

echo "merge-script-route: every merge gate with nothing to cut a command into words (#3772)"

# With lib/shell-words.py gone the reader loads and cuts nothing, so each gate judges the script a
# command runs by its words. The file is still found behind a shell's options.
T="$WORK/nowords"
mkdir -p "$T"
cp -RL "$HOOK_DIR/lib" "$T/lib"
rm -f "$T/lib/shell-words.py"
# Refused as a script judged by its words, or for the library a gate reads the merge's folder
# with: either way by a gate that had nothing to cut the command with.
by_words() {
  refused "$1" && { holds "$1" "nothing here could read its commands" || holds "$1" "lib/shell-words.py is missing" || holds "$1" "dev update registry"; }
}
words_n=0
while IFS= read -r h; do
  [ -n "$h" ] || continue
  cp "$HOOK_DIR/$h" "$T/$h"
  out="$(lost_gate "$T" "$h" 'bash ./ship.sh')"
  if by_words "$out"; then pass; else fail "control: $h with lib/shell-words.py missing let through a command that runs a merging script: $out"; fi
  out="$(lost_gate "$T" "$h" 'bash -o errexit ./ship.sh')"
  if by_words "$out"; then pass; else fail "$h with lib/shell-words.py missing let through a merging script run behind an option that takes a value: $out"; fi
  if holds "$out" "nothing here could read its commands"; then words_n=$((words_n + 1)); fi
  out="$(lost_gate "$T" "$h" 'bash +x ./ship.sh')"
  if by_words "$out"; then pass; else fail "$h with lib/shell-words.py missing let through a merging script run behind a flag written with a plus: $out"; fi
  out="$(lost_gate "$T" "$h" 'bash -o errexit ./quiet.sh')"
  if refused "$out"; then fail "control: $h with lib/shell-words.py missing refused a script that merges nothing, run behind an option that takes a value: $out"; else pass; fi
done <<< "$merge_gates"
if [ "$words_n" -ge 2 ]; then pass; else fail "control: fewer than two gates said the script behind an option was judged by its words, so the rows above are not about that reading: $words_n"; fi

echo "merge-script-route: every merge gate with a library of the reader missing (#3772)"

# The reader does not load without some of the libraries it loads in turn, and a gate that cannot
# load it refuses a merge naming the file that stopped the load, so the refusal is true whichever
# file is gone. Which libraries those are is found here, by taking each one the installer brings
# with the reader away in turn, so a library the reader comes to need is asked of every gate
# without a list anybody has to keep.
python3 "$HOOK_DIR/lib/install-hook-libs.py" "$HOOK_DIR/lib" "$WORK/readerset" merge-target.sh >/dev/null 2>&1 \
  || fail "lib/install-hook-libs.py could not install the reader with every library it loads"
gone_n=0
stops=""
for f in "$WORK/readerset"/*.sh; do
  [ -f "$f" ] || continue
  lost="${f##*/}"
  gone_n=$((gone_n + 1))
  T="$WORK/gone$gone_n"
  mkdir -p "$T"
  cp -RL "$HOOK_DIR/lib" "$T/lib"
  rm -f "$T/lib/$lost"
  # The copy is loaded by a script beside it, run as a process of its own, so no path made at run
  # time is sourced from here.
  printf '%s\n' '. "${BASH_SOURCE[0]%/*}/merge-target.sh" 2>/dev/null && declare -F mt_runs_merge >/dev/null' > "$T/lib/drive-load.sh"
  if bash "$T/lib/drive-load.sh"; then continue; fi
  stops="$stops $lost"
  while IFS= read -r h; do
    [ -n "$h" ] || continue
    cp "$HOOK_DIR/$h" "$T/$h"
    out="$(lost_gate "$T" "$h" 'gh pr merge 7 --squash')"
    if holds "$out" "exit=2" && holds "$out" "lib/$lost"; then pass
    else fail "$h with lib/$lost missing, which stops the reader loading, did not refuse a merge with exit 2 naming lib/$lost: $out"; fi
  done <<< "$merge_gates"
  # Outside that list, the hooks below load the reader and say so when it does not load: the
  # Monitor's gate refuses, and the review started after a push, which can stop nothing, says it
  # did not run.
  cp "$HOOK_DIR/monitor-action-gate.sh" "$T/monitor-action-gate.sh"
  out="$(lost_gate "$T" monitor-action-gate.sh 'gh pr merge 7 --squash' "" Monitor)"
  if holds "$out" "exit=2" && holds "$out" "lib/merge-target.sh did not load" && holds "$out" "lib/$lost"; then pass
  else fail "monitor-action-gate.sh with lib/$lost missing, which stops the reader loading, did not refuse a Monitor's merge with exit 2 naming lib/$lost: $out"; fi
  cp "$HOOK_DIR/ai-review-on-push.sh" "$T/ai-review-on-push.sh"
  out="$(lost_gate "$T" ai-review-on-push.sh 'git push origin main')"
  if holds "$out" "exit=0" && holds "$out" "LESSONS REVIEW ON PUSH DID NOT RUN" && holds "$out" "could not load lib/merge-target.sh" && holds "$out" "lib/$lost"; then pass
  else fail "ai-review-on-push.sh with lib/$lost missing, which stops the reader loading, did not say after a push that it did not run, naming lib/$lost: $out"; fi
done
# The control: the search above found the libraries it is known to find, so a search that found
# none did not pass every gate by asking nothing.
if holds "$stops " " merge-target.sh " && holds "$stops " " push-scope.sh "; then pass
else fail "control: taking each library away in turn did not find that the reader stops loading without itself and without lib/push-scope.sh; it found:$stops"; fi


script_route_result
