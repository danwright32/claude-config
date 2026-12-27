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
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mt-script.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
# The refused sign ins a gate could record are this suite's own, never this Mac's (claude-config#1626).
export MT_SIGNIN_LEDGER_DIR="$WORK/ledger"
# shellcheck source=lib/merge-target.sh
. "$HOOK_DIR/lib/merge-target.sh"

passed=0
failed=0
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }
pass() { passed=$((passed + 1)); }
holds() { case "$1" in *"$2"*) return 0 ;; *) return 1 ;; esac; }

REPO="$WORK/repo"
mkdir -p "$REPO/.git" "$REPO/scripts" "$REPO/sub" "$WORK/bin" "$WORK/elsewhere"
script() {  # $1 = path under the repository, stdin = its text
  cat > "$REPO/$1"; chmod +x "$REPO/$1"
}

# A script that merges: a merge to both questions, untold, with a sentence naming the script route
# and the file. $4 is the session's directory when it is not the repository.
merges() {  # $1 = command, $2 = a word the sentence must hold, $3 = what, $4 = session directory
  local dir="${4:-$REPO}"
  if ! mt_is_pr_merge "$1" "$dir"; then fail "$3: mt_is_pr_merge did not read it as a merge: $1"; return; fi
  if ! mt_runs_merge "$1" "$dir"; then fail "$3: mt_runs_merge did not read it as a merge: $1"; return; fi
  if ! mt_api_merge_untold "$1"; then fail "$3: mt_api_merge_untold let it through as a merge it can name: $1"; return; fi
  if [ "$MT_API_ROUTE" != untold ]; then fail "$3: the route was [$MT_API_ROUTE], not untold: $1"; return; fi
  if ! holds "$MT_API_WHY" "script file"; then fail "$3: the sentence does not name the script route: $MT_API_WHY"; return; fi
  if ! holds "$MT_API_WHY" "$2"; then fail "$3: the sentence does not say [$2]: $MT_API_WHY"; return; fi
  # Every gate asks the first filter before it loads the reader, so a form the filter drops is
  # read by no gate whatever the reader makes of it.
  if sent_on "$1"; then pass; else fail "$3: the first filter drops it, so no gate would read it: $1"; fi
}
# Does the first filter send a payload holding this command on to the reader?
sent_on() {  # $1 = command
  local esc="${1//\\/\\\\}"
  esc="${esc//\"/\\\"}"; esc="${esc//$'\n'/\\n}"; esc="${esc//$'\t'/\\t}"
  ( . "$HOOK_DIR/lib/merge-first-words.sh" && mfw_may_merge "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$esc\"}}" )
}
# No merge at all.
nomerge() {  # $1 = command, $2 = what, $3 = session directory
  local dir="${3:-$REPO}"
  if mt_is_pr_merge "$1" "$dir" || mt_runs_merge "$1" "$dir"; then fail "$2: read as a merge ($MT_ROUTE_WHY): $1"; return; fi
  if mt_api_merge_untold "$1"; then fail "$2: refused as a merge nothing can name ($MT_API_WHY): $1"; else pass; fi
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

echo "merge-script-route: a long text's newlines are made spaces by read (#3772)"

# A script's kept lines reach the readings as one text, and a line of it can be a whole program in
# a quoted word. bash 3.2 makes ${text//newline/ } cost the square of such a line, so the reader
# has one function for it, held here to the same answer as the pattern on every shape of text.
flat_rows=0
flat_texts="$(printf '%s\x1e' 'one line' $'two\nlines' $'\nstarts with one' $'ends with one\n' $'\n' $'\n\n\n' \
  $'an empty line\n\nbetween' $'  blanks kept  \n\ttabs kept\t\n  ' $'a back\\slash\\\nand $HOME and `tick`' 'x')"
while IFS= read -r -d $'\x1e' sample; do
  flat_rows=$((flat_rows + 1))
  if ! declare -F mt__flat >/dev/null; then fail "lib/merge-target.sh has no mt__flat, the one way it makes a text's newlines spaces"; continue; fi
  mt__flat "$sample"
  if [ "$MT__FLAT" = "${sample//$'\n'/ }" ]; then pass
  else fail "mt__flat made [$MT__FLAT] of text $flat_rows, where the pattern makes [${sample//$'\n'/ }]"; fi
  mt__flat "$sample" $'\x1d'
  if [ "$MT__FLAT" = "${sample//$'\n'/$'\x1d'}" ]; then pass
  else fail "mt__flat with a separator of its own made [$MT__FLAT] of text $flat_rows, where the pattern makes [${sample//$'\n'/$'\x1d'}]"; fi
done <<< "$flat_texts"
if [ "$flat_rows" -eq 10 ]; then pass; else fail "control: $flat_rows texts were asked of mt__flat, not the 10 written"; fi
# The empty text is no record of the list above, which read ends at its separator.
if declare -F mt__flat >/dev/null && mt__flat "" && [ "$MT__FLAT" = "" ]; then pass; else fail "mt__flat did not make the empty text of the empty text"; fi
slow_lines=""; slow_homes=""
for slow_home in merge-target.sh:mt__flat push-scope.sh:ps__flat; do
  slow_lib="${slow_home%%:*}"
  if grep -q "^${slow_home#*:}() {" "$HOOK_DIR/lib/$slow_lib" 2>/dev/null; then slow_homes+="$slow_lib "; fi
  slow_in="$(grep -n -v -E '^[[:space:]]*#' "$HOOK_DIR/lib/$slow_lib" 2>/dev/null | grep -F "//\$'\\n'/" | cut -c 1-80)"
  [ -z "$slow_in" ] || slow_lines+="lib/$slow_lib: $slow_in"$'\n'
done
if [ "$slow_homes" = "merge-target.sh push-scope.sh " ]; then pass
else fail "control: the search for a pattern substitution of a newline read [$slow_homes], not both libraries the reader's code lives in, each found by the function it makes a text's newlines spaces with (mt__flat in lib/merge-target.sh, ps__flat in lib/push-scope.sh)"; fi
if [ -z "$slow_lines" ]; then pass
else fail "the reader's code makes a text's newlines spaces by pattern substitution, which costs the square of a long text in bash 3.2; use ps__flat, or mt__flat in lib/merge-target.sh: $slow_lines"; fi
slow_found="$(printf '%s\n' '  cmd="${cmd//$'"'"'\n'"'"'/ }"' | grep -n -v -E '^[[:space:]]*#' | grep -F "//\$'\\n'/" | cut -c 1-80)"
if [ -n "$slow_found" ]; then pass
else fail "control: the search for a pattern substitution of a newline does not find one written out"; fi

echo "merge-script-route: a long script is read once, not once for each command naming a push (#3772)"

# Work counted, never seconds: a stand in python3 first on PATH writes one line for each start of
# the word reader. Nothing here is a measurement: the loop sets how many lines of the script name
# a push inside a quoted word and run none, and the bound is set far beneath a start for each of
# them and far above the few one reading needs. One line pushes, so the push reading is given the
# script at all; and the first command holds a substitution, so it is read on its own while the
# script's reading is held. The store has to keep the script's reading through that one, or each
# line after it that names a push is read with a start of its own.
LONG="$WORK/long"
mkdir -p "$LONG/bin"
long_py="$(command -v python3)"
printf '#!/bin/sh\necho start >> "%s"\nexec "%s" "$@"\n' "$LONG/starts" "$long_py" > "$LONG/bin/python3"
chmod +x "$LONG/bin/python3"
long_rows=1200
{
  printf 'seen="$(printf %%s "git push origin topic")"\n'
  long_n=0
  while [ "$long_n" -lt "$long_rows" ]; do
    printf 'echo "row %s"\nrefused "git push origin topic-%s" "%*s"\n: a line that runs nothing\n' \
      "$long_n" "$long_n" "$((long_n % 50))" ""
    long_n=$((long_n + 1))
  done
  printf 'git push origin topic\n'
} | script scripts/long-suite.sh
: > "$LONG/starts"
long_rc=0
( PATH="$LONG/bin:$PATH"; mt_is_pr_merge "bash scripts/long-suite.sh" "$REPO" ) || long_rc=$?
long_starts="$(grep -c start "$LONG/starts")"
if [ "$long_rc" -eq 1 ]; then pass
else fail "control: a long script that pushes a topic branch was not read as no merge (rc $long_rc)"; fi
if [ "$long_starts" -gt 0 ]; then pass
else fail "control: the stand in python3 counted no start of the word reader, so the count below measures nothing"; fi
long_bound=60
long_lines="$(grep -c '' "$REPO/scripts/long-suite.sh")"
long_pushes="$(grep -c 'git push' "$REPO/scripts/long-suite.sh")"
long_said="one reading of a script of $long_lines lines, $long_pushes of them naming a push, started the word reader $long_starts times, where the bound is $long_bound"
if [ "$long_starts" -le "$long_bound" ]; then pass
else fail "$long_said"; fi
if [ "$long_pushes" -gt "$((long_bound * 10))" ]; then pass
else fail "control: the long script names a push on $long_pushes lines, too few for a bound of $long_bound starts to tell one reading from a start for each"; fi
# The script counted is the one the loop writes: three lines a row, one of them naming a push,
# with the line that holds a substitution in front and the line that pushes after.
if [ "$long_lines" -eq "$((long_rows * 3 + 2))" ] && [ "$long_pushes" -eq "$((long_rows + 2))" ]; then pass
else fail "control: the long script holds $long_lines lines, $long_pushes of them naming a push, where $long_rows rows make $((long_rows * 3 + 2)) and $((long_rows + 2))"; fi
# The store asked directly, because the script above has its commands that hold a substitution
# read ahead and so asks for no reading while the script's own is held: a reading that brings
# more readings than the store's bound on readings asked for is still held after another command
# is read.
keep_text="$(keep_n=0; while [ "$keep_n" -lt 300 ]; do printf 'echo "row %s"\n' "$keep_n"; keep_n=$((keep_n + 1)); done)"
(
  PATH="$LONG/bin:$PATH"
  ps__forget; : > "$LONG/starts"
  ps__read "$keep_text" || :
  printf '%s' "${#PS__M_KEY[@]}" > "$LONG/keep.brought"
  ps__read 'echo "another command"' || :
  ps__read "$keep_text" || :
  grep -c start "$LONG/starts" > "$LONG/keep.starts"
)
if [ "$(cat "$LONG/keep.brought")" -gt "$PS__M_MAX" ]; then pass
else fail "control: a text of 300 commands brought $(cat "$LONG/keep.brought") readings, no more than the store's bound of $PS__M_MAX, so the row below holds nothing"; fi
if [ "$(cat "$LONG/keep.starts")" = 2 ]; then pass
else fail "a text whose reading brings more readings than the store's bound, then another command, then the same text again started the word reader $(cat "$LONG/keep.starts") times, not 2: the first reading was not held"; fi

echo "merge-script-route: a script's commands that hold a substitution and name a push are read in one start (#3772)"

# A command holding a substitution is in no reading the script's own reading brings, so each of
# these lines has to be read apart from the script before it can be asked whether it pushes. They
# are shaped as a suite's rows are, each taking a gate's answer for a push it only writes out, and
# there are enough of them that a start for each is far over the bound. Work counted as above,
# with the same stand in. The last line pushes a topic branch, so the push reading is given the
# script at all.
each_rows=400
{
  each_n=0
  while [ "$each_n" -lt "$each_rows" ]; do
    printf 'out="$(answer "$gate" "git push origin topic-%s")"\n' "$each_n"
    each_n=$((each_n + 1))
  done
  printf 'git push origin topic\n'
} | script scripts/each-suite.sh
each_bound=20
each_lines="$(grep -c '' "$REPO/scripts/each-suite.sh")"
each_held="$(grep -c '\$(.*git push' "$REPO/scripts/each-suite.sh")"
: > "$LONG/starts"
each_rc=0
( PATH="$LONG/bin:$PATH"; mt_is_pr_merge "bash scripts/each-suite.sh" "$REPO" ) || each_rc=$?
each_starts="$(grep -c start "$LONG/starts")"
if [ "$each_rc" -eq 1 ]; then pass
else fail "control: a script that pushes a topic branch after lines that only write a push out was not read as no merge (rc $each_rc)"; fi
if [ "$each_starts" -gt 0 ]; then pass
else fail "control: the stand in python3 counted no start of the word reader, so the count below measures nothing"; fi
if [ "$each_held" -gt "$((each_bound * 10))" ]; then pass
else fail "control: the script names a push inside a substitution on $each_held lines, too few for a bound of $each_bound starts to tell one start from a start for each"; fi
if [ "$each_starts" -le "$each_bound" ]; then pass
else fail "one reading of a script of $each_lines lines, $each_held of them naming a push inside a substitution, started the word reader $each_starts times, where the bound is $each_bound"; fi
# The same lines with the substitution written in backticks, which the commands read ahead are
# chosen by as well: left out, each such line costs a start again.
{
  each_n=0
  while [ "$each_n" -lt "$each_rows" ]; do
    printf 'out=`answer "$gate" "git push origin topic-%s"`\n' "$each_n"
    each_n=$((each_n + 1))
  done
  printf 'git push origin topic\n'
} | script scripts/tick-suite.sh
tick_held="$(grep -c '`.*git push' "$REPO/scripts/tick-suite.sh")"
: > "$LONG/starts"
tick_rc=0
( PATH="$LONG/bin:$PATH"; mt_is_pr_merge "bash scripts/tick-suite.sh" "$REPO" ) || tick_rc=$?
tick_starts="$(grep -c start "$LONG/starts")"
if [ "$tick_rc" -eq 1 ] && [ "$tick_starts" -gt 0 ] && [ "$tick_held" -gt "$((each_bound * 10))" ]; then pass
else fail "control: a script of $tick_held lines that write a push out inside backticks, then push a topic branch, was not read as no merge with the starts counted (rc $tick_rc, $tick_starts starts)"; fi
if [ "$tick_starts" -le "$each_bound" ]; then pass
else fail "one reading of a script with $tick_held lines naming a push inside backticks started the word reader $tick_starts times, where the bound is $each_bound"; fi

echo "merge-script-route: a script's pushes ask git about their folder once, not once for each push (#3772)"

# Work counted as above, with a stand in git first on PATH writing one line for each start. A push
# is judged only where there is a repository to ask, so the script stands in a real one, a clone
# of a bare one beside it whose default branch is main. Every line pushes a branch of its own
# from the one folder, so which repository a push runs in is one question however many there
# are, and the bound is set far beneath a start for each line.
COST="$WORK/cost"
mkdir -p "$COST/bin"
cost_git="$(command -v git)"
printf '#!/bin/sh\necho "start $*" >> "%s"\nexec "%s" "$@"\n' "$COST/git-starts" "$cost_git" > "$COST/bin/git"
chmod +x "$COST/bin/git"
(
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  export GIT_AUTHOR_NAME=suite GIT_AUTHOR_EMAIL=suite@example.invalid GIT_COMMITTER_NAME=suite GIT_COMMITTER_EMAIL=suite@example.invalid
  git init -q --bare -b main "$COST/remote.git"
  git clone -q "$COST/remote.git" "$COST/repo"
  git -C "$COST/repo" checkout -q -b main
  mkdir -p "$COST/repo/scripts"; printf 'fixture\n' > "$COST/repo/README"
  git -C "$COST/repo" add README && git -C "$COST/repo" commit -q -m base && git -C "$COST/repo" push -q origin main
  git -C "$COST/repo" remote set-head origin main
) >/dev/null 2>&1
cost_asks() {  # $1 = a script under the repository ; asks the gate's question of it with git's starts counted
  : > "$COST/git-starts"
  ( PATH="$COST/bin:$PATH"; export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1; mt_is_pr_merge "bash $1" "$COST/repo" )
}
pushes_rows=300
{
  pushes_n=0
  while [ "$pushes_n" -lt "$pushes_rows" ]; do
    printf 'git push origin topic-%05d\n' "$pushes_n"
    pushes_n=$((pushes_n + 1))
  done
} > "$COST/repo/scripts/pushes.sh"
pushes_rc=0
cost_asks scripts/pushes.sh || pushes_rc=$?
pushes_starts="$(grep -c '^start' "$COST/git-starts")"
pushes_bound=20
if [ "$(git -C "$COST/repo" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null)" = origin/main ]; then pass
else fail "control: the repository the pushes stand in has no default branch a push could be judged against, so the rows below ask about nothing"; fi
if [ "$pushes_rc" -eq 1 ]; then pass
else fail "control: a script that pushes $pushes_rows topic branches was not read as no merge (rc $pushes_rc)"; fi
if grep -q '^start .*symbolic-ref' "$COST/git-starts"; then pass
else fail "control: reading the script never asked git for the default branch, so its pushes were not judged and the count below measures nothing"; fi
if [ "$pushes_rows" -gt "$((pushes_bound * 10))" ]; then pass
else fail "control: the script pushes on $pushes_rows lines, too few for a bound of $pushes_bound starts to tell one question from a start for each"; fi
if [ "$pushes_starts" -le "$pushes_bound" ]; then pass
else fail "one reading of a script of $pushes_rows pushes from one folder started git $pushes_starts times, where the bound is $pushes_bound"; fi

echo "merge-script-route: a script's pushes that hold a substitution are emptied and read several to a start (#3772)"

# A push that holds a substitution is asked about again with the substitution emptied
# (lib/shell-words.py bare), and emptied it is a text of its own that has to be read: a start of
# the reader for each of the two, on every line of a script that pushes that way. Work counted
# as above, with the stand in python3, in the repository of the rows before. In the first
# script each line names a branch of its own outside its substitution, so no two lines are one
# text once emptied; in the second the branch is the substitution, so emptied they are all one
# text. The bound is set far beneath a start for each line.
subst_rows=300
subst_bound=40
{
  subst_n=0
  while [ "$subst_n" -lt "$subst_rows" ]; do
    printf 'git push origin "$(echo side)" topic-%05d\n' "$subst_n"
    subst_n=$((subst_n + 1))
  done
} > "$COST/repo/scripts/subst-own.sh"
{
  subst_n=0
  while [ "$subst_n" -lt "$subst_rows" ]; do
    printf 'git push origin "$(echo topic-%05d)"\n' "$subst_n"
    subst_n=$((subst_n + 1))
  done
} > "$COST/repo/scripts/subst-one.sh"
if [ "$(sed 's/\$([^)]*)/$()/' "$COST/repo/scripts/subst-own.sh" | sort -u | grep -c 'git push')" -eq "$subst_rows" ] \
  && [ "$(sed 's/\$([^)]*)/$()/' "$COST/repo/scripts/subst-one.sh" | sort -u | grep -c 'git push')" -eq 1 ]; then pass
else fail "control: with their substitutions emptied the lines of the two scripts are not $subst_rows texts and one text, so the rows below do not hold the two shapes they are about"; fi
if [ "$subst_rows" -gt "$((subst_bound * 5))" ]; then pass
else fail "control: the scripts push on $subst_rows lines, too few for a bound of $subst_bound starts to tell a few starts from one for each"; fi
for subst_kind in own one; do
  : > "$LONG/starts"
  subst_rc=0
  ( PATH="$LONG/bin:$PATH"; export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1; mt_is_pr_merge "bash scripts/subst-$subst_kind.sh" "$COST/repo" ) || subst_rc=$?
  subst_starts="$(grep -c start "$LONG/starts")"
  if [ "$subst_rc" -eq 1 ] && [ "$subst_starts" -gt 0 ]; then pass
  else fail "control: a script of $subst_rows pushes of topic branches, each holding a substitution (scripts/subst-$subst_kind.sh), was not read as no merge with the starts of the word reader counted (rc $subst_rc, $subst_starts starts)"; fi
  if [ "$subst_starts" -le "$subst_bound" ]; then pass
  else fail "one reading of a script of $subst_rows pushes that each hold a substitution (scripts/subst-$subst_kind.sh) started the word reader $subst_starts times, where the bound is $subst_bound"; fi
done

# The reader's own answer for several commands is what its bare mode prints for each alone, less
# the line breaks at its end, which a command substitution takes off what that mode prints.
bare_texts=('git push origin "$(git branch --show-current)"' 'out=$(cd A && git push)' 'x=`git push` && echo "$(date)"'
  "echo 'a quote that never closes \$(git push" 'git push "$(echo a substitution that never closes' '' $'echo "$(date)"\n\n'
  "$(printf 'echo "caf\303\251 $(date)" && git push')" 'git push origin topic' $'git push origin "$(\ngit branch\n)" topic')
bare_want=""; bare_head=""; bare_emptied=0
for bare_t in "${bare_texts[@]}"; do
  bare_one="$(printf '%s' "$bare_t" | python3 "$HOOK_DIR/lib/shell-words.py" bare)"
  [ "$bare_one" = "$bare_t" ] || bare_emptied=$((bare_emptied + 1))
  bare_head+="${bare_head:+ }b"; bare_want+="$bare_one"$'\x1e'
done
bare_got="$(printf '%s\x1e' "${bare_texts[@]}" | python3 "$HOOK_DIR/lib/shell-words.py" bare-each "${#bare_texts[@]}"; printf '%s' "$?")"
if [ "$bare_emptied" -ge 5 ] && [ "$bare_emptied" -lt "${#bare_texts[@]}" ]; then pass
else fail "control: of ${#bare_texts[@]} commands the bare mode emptied $bare_emptied, so the row below does not hold both a command it changes and one it leaves"; fi
if [ "$bare_got" = "$bare_head"$'\x1e'"${bare_want}0" ]; then pass
else fail "lib/shell-words.py bare-each did not print, for ${#bare_texts[@]} commands, a word for each and then what its bare mode prints for each: [$(printf '%s' "$bare_got" | tr '\034\035\036\037' '~^|,' | cut -c 1-300)]"; fi
bare_got="$(printf '%s\x1e' 'git push "$(date)"' $'echo a\x1eb "$(date)"' | python3 "$HOOK_DIR/lib/shell-words.py" bare-each 2; printf '%s' "$?")"
if [ "$bare_got" = 65 ]; then pass
else fail "lib/shell-words.py bare-each did not exit 65 printing nothing for two commands that arrive as three: [$(printf '%s' "$bare_got" | tr '\034\035\036\037' '~^|,' | cut -c 1-120)]"; fi

# Emptied several to a start or with a start of its own, a command is kept or dropped the same.
# Each line is asked about alone, where it is emptied with a start of its own as one command
# always was, and the text of them all is asked about whole. The lines hold a push outside its
# substitution, which stays; a push inside one, where the command holding it is dropped and the
# push stays; both again in backticks; lines that hold a substitution and no push; and one line
# twice. The text is asked about three times: with the reader as it is; with one whose start of
# several fails; and with one whose start of several answers for fewer commands than it was
# handed. From a start that fails or answers short nothing is taken, and every line is emptied
# alone, so the three answers are one answer and only the starts differ.
acts_lines=('git push origin "$(echo a)" one' 'out=$(git push origin two)' 'git push origin `echo c` three'
  'v=`git push origin four`' 'echo "$(date)" five' 'git push origin "$(echo f)" six' 'w="$(git push origin seven)"'
  'git push origin "$(echo h)" eight' 'git push origin "$(echo a)" one' 'git push origin "$(echo j)" ten'
  'x=$(git push origin eleven)' 'git push origin "$(echo l)" twelve' 'y=`echo "$(date)"`' 'git push origin "$(echo n)" fourteen')
acts_want=""
for acts_line in "${acts_lines[@]}"; do
  acts_want+="$(ps__forget; ps__action_records "$acts_line" ps_is_git_push)"
done
acts_kept="${acts_want//[!$'\x1e']/}"
if [ "${#acts_kept}" -eq 12 ] && ! holds "$acts_want" 'out=' && ! holds "$acts_want" 'v=' && ! holds "$acts_want" 'echo "$(date)"' && holds "$acts_want" 'origin eleven'; then pass
else fail "control: asked about one at a time, the ${#acts_lines[@]} lines gave ${#acts_kept} pushes, not 12 with every command that only holds one dropped: [$(printf '%s' "$acts_want" | tr '\034\035\036\037' '~^|,')]"; fi
mkdir -p "$LONG/acts-bin"
printf '#!/bin/sh\necho start >> "%s"\ncase " $* " in *" bare-each "*)\n  echo several >> "%s"\n  case "$(cat "%s")" in\n    fail) exit 1 ;;\n    short) cat > /dev/null; printf "b\\036git push\\036"; exit 0 ;;\n  esac ;;\nesac\nexec "%s" "$@"\n' \
  "$LONG/starts" "$LONG/acts-several" "$LONG/acts-how" "$long_py" > "$LONG/acts-bin/python3"
chmod +x "$LONG/acts-bin/python3"
for acts_how in whole fail short; do
  : > "$LONG/starts"; : > "$LONG/acts-several"
  printf '%s' "$acts_how" > "$LONG/acts-how"
  acts_got="$(PATH="$LONG/acts-bin:$PATH"; ps__forget; ps__action_records "$(printf '%s\n' "${acts_lines[@]}")" ps_is_git_push; printf 'rc=%s' "$?")"
  if [ "$acts_got" = "${acts_want}rc=0" ]; then pass
  else fail "a text of ${#acts_lines[@]} lines, asked about whole with the reader's start of several set to $acts_how, gave other pushes than its lines give asked about one at a time: [$(printf '%s' "$acts_got" | tr '\034\035\036\037' '~^|,')] where the lines alone give [$(printf '%s' "$acts_want" | tr '\034\035\036\037' '~^|,')]"; fi
  printf '%s %s\n' "$(grep -c start "$LONG/starts")" "$(grep -c several "$LONG/acts-several")" > "$LONG/acts-$acts_how.n"
done
read -r acts_whole_starts acts_whole_several < "$LONG/acts-whole.n"
read -r acts_fail_starts acts_fail_several < "$LONG/acts-fail.n"
read -r acts_short_starts acts_short_several < "$LONG/acts-short.n"
# The starts say which way the lines were emptied: several to a start more than once with the
# reader as it is, and once and never again where that start failed or answered short, with a
# start for each line after it.
if [ "$acts_whole_several" -ge 2 ] && [ "$acts_fail_several" -eq 1 ] && [ "$acts_short_several" -eq 1 ] \
  && [ "$acts_fail_starts" -gt "$acts_whole_starts" ] && [ "$acts_short_starts" -gt "$acts_whole_starts" ]; then pass
else fail "control: the text was not emptied several to a start more than once with the reader as it is ($acts_whole_several such starts of $acts_whole_starts), and once and no more where that start failed ($acts_fail_several of $acts_fail_starts) or answered short ($acts_short_several of $acts_short_starts)"; fi

echo "merge-script-route: a script twice as long costs about twice the work, whatever the length of its lines (#3772)"

# Work counted, never seconds: a DEBUG trap inherited by every function and subshell writes one
# byte for each command bash runs while one question is asked of a script. The lines are all one
# length, the shape where a store of readings that finds a text by its length alone compares each
# line with every line kept before it, so twice the lines cost four times the work. The bound
# sits between twice and four times.
steps_of() {  # $1 = how many lines ; writes scripts/steps-$1.sh and prints the commands run to read it
  local n=0
  {
    while [ "$n" -lt "$1" ]; do
      printf 'out="$(answer "$gate" "git push origin topic-%05d")"\n' "$n"
      n=$((n + 1))
    done
    printf 'git push origin topic\n'
  } | script "scripts/steps-$1.sh"
  : > "$LONG/steps-$1"
  ( set -T; trap 'printf x >&9' DEBUG; mt_is_pr_merge "bash scripts/steps-$1.sh" "$REPO" ) 9>> "$LONG/steps-$1" || :
  wc -c < "$LONG/steps-$1" | tr -d ' '
}
steps_few_lines=150
steps_many_lines=$((steps_few_lines * 2))
steps_few="$(steps_of "$steps_few_lines")"
steps_many="$(steps_of "$steps_many_lines")"
steps_lengths="$(awk 'NR <= '"$steps_many_lines"' { print length($0) }' "$REPO/scripts/steps-$steps_many_lines.sh" | sort -u | grep -c '')"
if [ "$steps_lengths" -eq 1 ]; then pass
else fail "control: the lines of the script are of $steps_lengths lengths, not one, so the row below does not hold the shape it is about"; fi
if [ "$steps_few" -gt "$((steps_few_lines * 20))" ]; then pass
else fail "control: reading a script of $steps_few_lines lines counted $steps_few commands, too few to be the reading, so the trap counted nothing"; fi
if [ "$((steps_many * 2))" -le "$((steps_few * 5))" ]; then pass
else fail "a script of $steps_many_lines lines of one length cost $steps_many commands to read where one of $steps_few_lines lines cost $steps_few: more than two and a half times the work for twice the lines"; fi

echo "merge-script-route: a command that sets twice as many names costs about twice the work to keep their values (#3772)"

# Every value a command gives a name is kept for the second reading of its curl, wget and push
# commands, and a long suite sets hundreds of names. Work counted as above, for the keeping
# alone: a store that walks every value kept for each value added costs four times the work for
# twice the names. The library is read afresh in the subshell, so the store starts empty.
names_steps() {  # $1 = how many names ; prints the commands run to keep one value for each
  : > "$LONG/names-$1"
  (
    . "$HOOK_DIR/lib/merge-target.sh"
    names_n=0
    set -T; trap 'printf x >&9' DEBUG
    while [ "$names_n" -lt "$1" ]; do mt__hvar_set "name_$names_n=value $names_n"; names_n=$((names_n + 1)); done
    trap - DEBUG
    mt__hvar_set "name_0=value 0"; mt__hvar_set "name_0=another"
    names_same=0
    while [ "$names_same" -lt 40 ]; do mt__hvar_set "name_1=value $names_same of many"; names_same=$((names_same + 1)); done
    printf '%s' "${#MT__HV_NAMES[@]}" > "$LONG/names-$1.kept"
  ) 9>> "$LONG/names-$1"
  wc -c < "$LONG/names-$1" | tr -d ' '
}
names_few_count=150
names_many_count=$((names_few_count * 2))
names_few="$(names_steps "$names_few_count")"
names_many="$(names_steps "$names_many_count")"
if [ "$names_few" -gt "$((names_few_count * 5))" ]; then pass
else fail "control: keeping a value for each of $names_few_count names counted $names_few commands, too few to be the keeping, so the trap counted nothing"; fi
if [ "$((names_many * 2))" -le "$((names_few * 5))" ]; then pass
else fail "keeping a value for each of $names_many_count names cost $names_many commands where $names_few_count names cost $names_few: more than two and a half times the work for twice the names"; fi
# What is kept is what was always kept: one value for each name, a value given again not kept
# twice, a second value of a name kept beside the first, and no more values of one name than one
# past what the fillings read, however many it is given.
names_want=$((names_many_count + 1 + MT_HTTP_FILLINGS))
if [ "$(cat "$LONG/names-$names_many_count.kept")" = "$names_want" ]; then pass
else fail "after $names_many_count names were given one value each, one of them the same value again and another, and one of them 40 values more, $(cat "$LONG/names-$names_many_count.kept") values are kept, not $names_want"; fi

echo "merge-script-route: finding a command among the records kept costs the same however many are kept (#3772)"

# Where a push runs is asked of each push of a script by its text (ps__record_of), so a lookup
# that walks every record kept costs four times the work for twice the pushes. Work counted as
# above, for the lookups alone: each command of a reading looked up once, in a store emptied
# first. Each has to be found at its own place in the reading, the lowest place its text is kept
# at, and not at the copy kept after the reading for a command that is alone.
lookup_steps() {  # $1 = how many commands ; prints the commands run to look each of them up
  : > "$LONG/lookup-$1"
  (
    lookup_n=0; lookup_all=()
    while [ "$lookup_n" -lt "$1" ]; do
      lookup_all[$lookup_n]="$(printf 'git push origin topic-%05d' "$lookup_n")"; lookup_n=$((lookup_n + 1))
    done
    ps__forget; ps__read "$(printf '%s\n' "${lookup_all[@]}")" || :
    lookup_n=0; lookup_right=0
    set -T; trap 'printf x >&9' DEBUG
    for lookup_text in "${lookup_all[@]}"; do
      if ps__record_of "$lookup_text" && [ "$PS__REC" -eq "$lookup_n" ]; then lookup_right=$((lookup_right + 1)); fi
      lookup_n=$((lookup_n + 1))
    done
    trap - DEBUG
    ps__record_of 'a command no reading holds'; printf '%s %s %s' "$lookup_right" "$?" "${#PS__R_TEXT[@]}" > "$LONG/lookup-$1.found"
  ) 9>> "$LONG/lookup-$1"
  wc -c < "$LONG/lookup-$1" | tr -d ' '
}
lookup_few_count=200
lookup_many_count=$((lookup_few_count * 2))
lookup_few="$(lookup_steps "$lookup_few_count")"
lookup_many="$(lookup_steps "$lookup_many_count")"
if [ "$(cat "$LONG/lookup-$lookup_many_count.found")" = "$lookup_many_count 1 $((lookup_many_count * 2))" ]; then pass
else fail "control: of $lookup_many_count commands of one reading, those found at their own place, the answer for a command no reading holds, and the records kept were [$(cat "$LONG/lookup-$lookup_many_count.found")], not [$lookup_many_count 1 $((lookup_many_count * 2))]"; fi
if [ "$lookup_few" -gt "$((lookup_few_count * 3))" ]; then pass
else fail "control: looking up $lookup_few_count commands counted $lookup_few commands run, too few to be the lookups, so the trap counted nothing"; fi
if [ "$((lookup_many * 2))" -le "$((lookup_few * 5))" ]; then pass
else fail "looking up each of $lookup_many_count commands of a reading cost $lookup_many commands run where $lookup_few_count cost $lookup_few: more than two and a half times the work for twice the commands"; fi

# The number a text is filed under is worked out from its letters and digits, so commands of
# one length that differ only in the signs between them share it, and a lookup that compares
# every text filed under one number costs four times the work for twice the texts. Work counted
# as above: a text whose lines differ only in dashes and dots is kept, and each line is then
# looked up as a record and as a reading. The first line stands again at the end, and is still
# found at the first of its two places.
signs_steps() {  # $1 = how many lines ; prints the commands run to look each of them up, both ways
  : > "$LONG/signs-$1"
  (
    signs_n=0; signs_all=()
    while [ "$signs_n" -lt "$1" ]; do
      signs_w=""; signs_b=0
      while [ "$signs_b" -lt 12 ]; do
        if [ "$(( (signs_n >> signs_b) & 1 ))" = 1 ]; then signs_w+="-"; else signs_w+="."; fi
        signs_b=$((signs_b + 1))
      done
      signs_all[$signs_n]="echo topic$signs_w"; signs_n=$((signs_n + 1))
    done
    ps__key "${signs_all[0]}"; signs_first=$PS__K; ps__key "${signs_all[$(($1 / 2))]}"; signs_mid=$PS__K; ps__key "${signs_all[$(($1 - 1))]}"
    signs_shared=0; if [ "$signs_first" = "$signs_mid" ] && [ "$signs_first" = "$PS__K" ]; then signs_shared=1; fi
    ps__forget; ps__read "$(printf '%s\n' "${signs_all[@]}" "${signs_all[0]}")" || :
    signs_n=0; signs_recs=0; signs_reads=0
    set -T; trap 'printf x >&9' DEBUG
    for signs_t in "${signs_all[@]}"; do
      if ps__record_of "$signs_t" && [ "$PS__REC" -eq "$signs_n" ]; then signs_recs=$((signs_recs + 1)); fi
      if ps__held "$signs_t" && [ "${PS__M_KEY[$PS__HIT]}" = "$signs_t" ] && [ "${PS__M_FIRST[$PS__HIT]}" -gt "$1" ]; then signs_reads=$((signs_reads + 1)); fi
      signs_n=$((signs_n + 1))
    done
    trap - DEBUG
    ps__held 'echo topic,,,,,,,,,,,,'; signs_none=$?
    ps__held "${signs_all[0]}"; signs_one=${PS__M_FIRST[$PS__HIT]}; ps__held "${signs_all[1]}"
    printf '%s %s %s %s %s %s' "$signs_recs" "$signs_reads" "$signs_none" "$signs_shared" "$((PS__M_FIRST[PS__HIT] - signs_one))" "${#PS__R_TEXT[@]}" > "$LONG/signs-$1.found"
  ) 9>> "$LONG/signs-$1"
  wc -c < "$LONG/signs-$1" | tr -d ' '
}
signs_few_count=400
signs_many_count=$((signs_few_count * 2))
signs_few="$(signs_steps "$signs_few_count")"
signs_many="$(signs_steps "$signs_many_count")"
# Each line found at its own place as a record and as a reading of its own, a text no reading
# holds found nowhere, every line under one number, and the first line's reading the one kept
# just before the second line's, which is where the first of its two stands.
if [ "$(cat "$LONG/signs-$signs_many_count.found")" = "$signs_many_count $signs_many_count 1 1 1 $((signs_many_count * 2 + 2))" ]; then pass
else fail "control: of $signs_many_count lines that differ only in their signs, those found at their own place as a record and as a reading, the answer for a text no reading holds, whether they share one number, how far the first line's reading stands before the second's, and the records kept were [$(cat "$LONG/signs-$signs_many_count.found")], not [$signs_many_count $signs_many_count 1 1 1 $((signs_many_count * 2 + 2))]"; fi
if [ "$signs_few" -gt "$((signs_few_count * 6))" ]; then pass
else fail "control: looking up $signs_few_count lines counted $signs_few commands run, too few to be the lookups, so the trap counted nothing"; fi
if [ "$((signs_many * 2))" -le "$((signs_few * 5))" ]; then pass
else fail "looking up each of $signs_many_count lines that differ only in their signs cost $signs_many commands run where $signs_few_count cost $signs_few: more than two and a half times the work for twice the lines"; fi

# Who pays for the finer number those lines are then found by. One command written many times
# over never does: the first kept answers at once, so its number is never marked. Once a number
# is marked, a text kept afterwards is found whether it shares that number or only its length,
# and forgetting the readings forgets the marks and the lists by the finer number.
(
  fine_n=0; fine_all=()
  while [ "$fine_n" -lt 300 ]; do fine_all[$fine_n]="echo topic"; fine_n=$((fine_n + 1)); done
  ps__forget; ps__read "$(printf '%s\n' "${fine_all[@]}")" || :
  fine_ok=0
  for fine_t in "${fine_all[@]}"; do
    if ps__held "$fine_t" && ps__record_of "$fine_t" && [ "$PS__REC" -eq 0 ]; then fine_ok=$((fine_ok + 1)); fi
  done
  printf '%s %s' "$fine_ok" "${#PS__M_SPLIT[@]}" > "$LONG/fine.same"
  fine_n=0; fine_all=()
  while [ "$fine_n" -lt 200 ]; do
    fine_w=""; fine_b=0
    while [ "$fine_b" -lt 12 ]; do
      if [ "$(( (fine_n >> fine_b) & 1 ))" = 1 ]; then fine_w+="-"; else fine_w+="."; fi
      fine_b=$((fine_b + 1))
    done
    fine_all[$fine_n]="echo topic$fine_w"; fine_n=$((fine_n + 1))
  done
  ps__forget; ps__read "$(printf '%s\n' "${fine_all[@]}")" || :
  fine_before=${#PS__M_SPLIT[@]}
  ps__held "${fine_all[199]}"; fine_last=$?
  fine_marked=${#PS__M_SPLIT[@]}
  fine_later=0
  for fine_t in 'echo topic,,,,,,,,,,,,' 'echo other-.-.-.-.-.-.'; do
    ps__held "$fine_t" && fine_later=$((fine_later + 100))
    ps__read "$fine_t" || :
    if ps__held "$fine_t" && [ "${PS__M_KEY[$PS__HIT]}" = "$fine_t" ] && ps__record_of "$fine_t" && [ "${PS__R_TEXT[$PS__REC]}" = "$fine_t" ]; then fine_later=$((fine_later + 1)); fi
  done
  fine_ok=0; fine_n=0
  for fine_t in "${fine_all[@]}"; do
    if ps__held "$fine_t" && [ "${PS__M_KEY[$PS__HIT]}" = "$fine_t" ] && ps__record_of "$fine_t" && [ "$PS__REC" -eq "$fine_n" ]; then fine_ok=$((fine_ok + 1)); fi
    fine_n=$((fine_n + 1))
  done
  # The lists by the finer number stand in the arrays of the lists by number (every array whose
  # name starts PS__M_AT_), so those are counted: held before the readings are forgotten, or the
  # count of none afterwards would say nothing.
  fine_held=0; [ "$(set | grep -c "^PS__M_AT_")" -eq 0 ] || fine_held=1
  ps__forget
  printf '%s %s %s %s %s %s %s' "$fine_before" "$fine_last" "$fine_marked" "$fine_later" "$fine_ok" "$fine_held" "${#PS__M_SPLIT[@]}$(set | grep -c "^PS__M_AT_")" > "$LONG/fine.signs"
)
if [ "$(cat "$LONG/fine.same")" = "300 0" ]; then pass
else fail "of 300 lines that are one command, those found at the first place it is kept at, and the numbers marked for a finer one, were [$(cat "$LONG/fine.same")], not [300 0]: one command written many times over pays for the finer number"; fi
if [ "$(cat "$LONG/fine.signs")" = "0 0 1 2 200 1 00" ]; then pass
else fail "for 200 lines that differ only in their signs: the numbers marked before any lookup, the answer for the last line, the numbers marked after it, the two texts kept afterwards and found (one of that number, one only of that length; 100 more for one found before it was kept), the lines found at their own place afterwards, whether an array of the lists was held before the readings were forgotten, and the marks and the arrays of the lists left once they are were [$(cat "$LONG/fine.signs")], not [0 0 1 2 200 1 00]"; fi

# Texts filed in one list are told apart only by the compare of the text itself, in each kind of
# list: by length, by number and by the finer number. These three texts share a length and both
# numbers (the finer number reads a text's signs in their order, whatever letters stand between
# them); two are kept and the third is not. Each kept one has to be found at its own place, the
# place a walk of everything kept finds it at, and the third nowhere: a lookup that took the
# first text filed for the one asked about would answer with another command's record.
(
  twin_a='echo topic-...........'; twin_b='echo topi-c...........'; twin_c='echo top-ic...........'
  ps__key2 "$twin_a"; twin_k=$PS__K; twin_k2=$PS__K2; twin_shared=0
  for twin_t in "$twin_b" "$twin_c"; do
    ps__key2 "$twin_t"
    if [ "$twin_t" != "$twin_a" ] && [ "${#twin_t}" -eq "${#twin_a}" ] && [ "$PS__K" = "$twin_k" ] && [ "$PS__K2" = "$twin_k2" ]; then twin_shared=$((twin_shared + 1)); fi
  done
  # Sets twin_out, in this shell so that what a lookup marks stays: how many of the four lookups
  # of the two kept texts find the text's own place, the two answers for the text not kept, and
  # how the lists of the texts' length then stand, the readings' and the records' (nothing for
  # lists by length, 1 for lists by number, 2 where a number's list was moved by the finer one).
  twin_asks() {
    local t k at right=0 none
    for t in "$twin_a" "$twin_b"; do
      at=""; k=0
      while [ "$k" -lt "${#PS__R_TEXT[@]}" ]; do if [ "${PS__R_TEXT[$k]}" = "$t" ]; then at=$k; break; fi; k=$((k + 1)); done
      if [ -n "$at" ] && ps__record_of "$t" && [ "$PS__REC" -eq "$at" ]; then right=$((right + 1)); fi
      at=""; k=0
      while [ "$k" -lt "${#PS__M_KEY[@]}" ]; do if [ "${PS__M_KEY[$k]}" = "$t" ]; then at=$k; break; fi; k=$((k + 1)); done
      if [ -n "$at" ] && ps__held "$t" && [ "$PS__HIT" -eq "$at" ]; then right=$((right + 1)); fi
    done
    ps__record_of "$twin_c"; none="$?"; ps__held "$twin_c"; none+="$?"
    twin_out="$right $none ${PS__M_KEYED[$(( ${#twin_a} * 2 ))]-},${PS__M_KEYED[$(( ${#twin_a} * 2 + 1 ))]-}"
  }
  # By length: the two are all that is kept of their length.
  ps__forget; ps__read "$(printf '%s\n' "$twin_a" "$twin_b")" || :
  twin_asks; twin_len="$twin_out"
  # By number: among many lines of their length whose letters differ, so that the length's list
  # is moved into the lists by number and the two share a short one.
  twin_n=0; twin_all=()
  while [ "$twin_n" -lt 300 ]; do printf -v twin_t 'echo n%04d............' "$twin_n"; twin_all[$twin_n]="$twin_t"; twin_n=$((twin_n + 1)); done
  ps__forget; ps__read "$(printf '%s\n' "${twin_all[@]}" "$twin_a" "$twin_b")" || :
  twin_asks; twin_num="$twin_out ${#PS__M_SPLIT[@]}"
  # By the finer number: among many lines that differ from them only in their signs, so that the
  # number's long list is moved by the finer number at the first lookup of a text not filed first.
  twin_n=0; twin_all=()
  while [ "$twin_n" -lt 200 ]; do
    twin_w=""; twin_s=0
    while [ "$twin_s" -lt 12 ]; do
      if [ "$(( (twin_n >> twin_s) & 1 ))" = 1 ]; then twin_w+="-"; else twin_w+="."; fi
      twin_s=$((twin_s + 1))
    done
    twin_all[$twin_n]="echo topic$twin_w"; twin_n=$((twin_n + 1))
  done
  ps__forget; ps__read "$(printf '%s\n' "${twin_all[@]}" "$twin_b")" || :
  twin_asks; twin_fine="$twin_out ${#PS__M_SPLIT[@]}"
  printf '%s|%s|%s|%s' "$twin_shared" "$twin_len" "$twin_num" "$twin_fine" > "$LONG/twin.found"
)
if [ "$(cat "$LONG/twin.found")" = "2|4 11 ,|4 11 1,1 0|4 11 2,2 2" ]; then pass
else fail "of three texts that share a length and both numbers, two of them kept: how many of the other two share all three with the first, then for lists by length, by number and by the finer number, how many of the four lookups of the kept two (as a record and as a reading) found the text's own place, the answers for the text not kept (1 is not found), how the lists of that length were marked (readings, records), and the numbers marked for a finer one, were [$(cat "$LONG/twin.found")], not [2|4 11 ,|4 11 1,1 0|4 11 2,2 2]: a text was taken for another filed in the same list, or the texts were not filed in one list"; fi

echo "merge-script-route: a text is filed and found by its number without a walk of every number kept (#3772)"

# The lists by number stand at places of an array, and bash 3.2 walks an array from its head to
# read or to set one place. With every number in one array, each text filed and each text looked
# up costs a walk of them all: four times the walking for twice the texts. A walk is no command,
# so no count of commands run sees it. What is counted is what bounds it: the places held by the
# fullest array of those lists (every array whose name starts PS__M_AT), once commands of one
# length are kept, enough of them to be filed by number, with each still found at its own place
# as a record and at its own reading.
spread_count() {  # $1 = how many commands ; prints the places in the fullest array, in all of them, and the commands found
  (
    spread_n=0; spread_all=()
    while [ "$spread_n" -lt "$1" ]; do
      printf -v spread_text 'git push origin topic-%05d' "$spread_n"
      spread_all[$spread_n]="$spread_text"; spread_n=$((spread_n + 1))
    done
    ps__forget; ps__read "$(printf '%s\n' "${spread_all[@]}")" || :
    spread_most=0; spread_sum=0
    for spread_name in "${!PS__M_AT@}"; do
      eval "spread_one=\${#${spread_name}[@]}"
      spread_sum=$((spread_sum + spread_one))
      [ "$spread_one" -le "$spread_most" ] || spread_most=$spread_one
    done
    spread_n=0; spread_right=0
    for spread_text in "${spread_all[@]}"; do
      if ps__record_of "$spread_text" && [ "$PS__REC" -eq "$spread_n" ] && ps__held "$spread_text" \
        && [ "${PS__M_KEY[$PS__HIT]}" = "$spread_text" ] && [ "${PS__M_FIRST[$PS__HIT]}" -ge "$1" ]; then spread_right=$((spread_right + 1)); fi
      spread_n=$((spread_n + 1))
    done
    ps__held 'a command no reading holds'; spread_none=$?
    ps__forget
    printf '%s %s %s %s %s' "$spread_most" "$spread_sum" "$spread_right" "$spread_none" "$(set | grep -c '^PS__M_AT_')"
  )
}
spread_texts=800
read -r spread_most spread_sum spread_right spread_none spread_left <<< "$(spread_count "$spread_texts")"
# Each command found at its own place both ways, a text no reading holds found nowhere, and no
# array of the lists left once the readings are forgotten.
if [ "$spread_right $spread_none $spread_left" = "$spread_texts 1 0" ]; then pass
else fail "control: of $spread_texts commands of one length, those found at their own place as a record and at their own reading, the answer for a text no reading holds, and the arrays of lists by number left once the readings are forgotten were [$spread_right $spread_none $spread_left], not [$spread_texts 1 0]"; fi
# Every command has a list as a record and one as a reading, so fewer lists than commands means
# the arrays counted are not the ones the lists are kept in, and the row below holds nothing.
if [ "$spread_sum" -ge "$spread_texts" ]; then pass
else fail "control: $spread_texts commands of one length left $spread_sum lists by number in the arrays whose names start PS__M_AT, fewer than the commands, so the lists are kept somewhere this row does not count"; fi
if [ "$((spread_most * 20))" -le "$spread_sum" ]; then pass
else fail "of the $spread_sum lists by number kept for $spread_texts commands of one length, one array holds $spread_most: more than a twentieth, so filing or finding a text walks a share of every number kept, and twice the commands costs more than twice the walking"; fi

# The commands read several to a start are kept as the reading each gets read alone, field for
# field, so no answer can differ by which way a command was read. Every shape the store tells
# apart: a plain command, one holding a substitution, a push with one, a quote that never closes
# (the crude cut), nothing, blanks, a wrapper, words that hold the separator once the shell has
# read them, a command written twice, letters outside ASCII, and a here document.
each_texts=('git push origin topic' 'out="$(answer "$gate" "git push origin topic-1")"'
  'git push origin "$(git branch --show-current)"' "echo 'never closed && git push" '' '   '
  "bash -c 'cd repo && git push origin topic'" "printf \$'a\\x1eb\\x1ec' \"\$(date)\" && git push"
  'out="$(answer "$gate" "git push origin topic-1")"' "$(printf 'echo "caf\303\251 $(date)" && git push')"
  $'cat <<EOF\ngit push $(date)\nEOF\ngit push origin topic')
each_dump() {  # $1 = command ; prints the reading this shell holds of it, or makes
  local rc i end
  ps__read "$1"; rc=$?
  printf 'rc=%s' "$rc"
  [ "$rc" -ne 1 ] || return 0
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    printf '\x1e%s\x1c%s\x1c%s\x1c%s\x1c%s\x1c%s\x1c%s\x1c%s\x1c%s' "${PS__R_DIR[$i]}" "${PS__R_TEXT[$i]}" "${PS__R_WORDS[$i]}" \
      "${PS__R_GITDIR[$i]}" "${PS__R_CMD[$i]}" "${PS__R_ASSIGNS[$i]}" "${PS__R_TOOL[$i]}" "${PS__R_WRAP[$i]}" "${PS__R_AT[$i]-not kept}"
    i=$((i + 1))
  done
}
each_compare() {  # $1 = a name for the files, the rest = commands ; the dumps and the counts of starts, in files
  local name="$1" t n=0
  shift
  (
    PATH="$LONG/bin:$PATH"
    for t in "$@"; do ps__forget; each_dump "$t" > "$LONG/$name.alone.$n"; n=$((n + 1)); done
    ps__forget; : > "$LONG/starts"
    if declare -F ps__read_each >/dev/null; then ps__read_each "$@"; fi
    grep -c start "$LONG/starts" > "$LONG/$name.starts-each"
    : > "$LONG/starts"; n=0
    for t in "$@"; do each_dump "$t" > "$LONG/$name.each.$n"; n=$((n + 1)); done
    grep -c start "$LONG/starts" > "$LONG/$name.starts-after"
  )
}
each_compare whole "${each_texts[@]}"
each_n=0
while [ "$each_n" -lt "${#each_texts[@]}" ]; do
  if [ -s "$LONG/whole.alone.$each_n" ] && cmp -s "$LONG/whole.alone.$each_n" "$LONG/whole.each.$each_n"; then pass
  else fail "command $each_n read among several to a start is kept as another reading than the one it gets read alone: [$(tr '\034\035\036\037' '~^|,' < "$LONG/whole.each.$each_n")] where alone gives [$(tr '\034\035\036\037' '~^|,' < "$LONG/whole.alone.$each_n")]"; fi
  each_n=$((each_n + 1))
done
if [ "$each_n" -eq 11 ]; then pass; else fail "control: $each_n commands were compared, not the 11 written"; fi
if grep -q '^rc=3' "$LONG/whole.alone.3" && grep -q '^rc=0' "$LONG/whole.alone.0"; then pass
else fail "control: the commands compared do not hold both a reading that can be trusted and one from the crude cut"; fi
if [ "$(cat "$LONG/whole.starts-each")" = 1 ]; then pass
else fail "the commands handed over together were read with $(cat "$LONG/whole.starts-each") starts of the word reader, not one"; fi
if [ "$(cat "$LONG/whole.starts-after")" = 0 ]; then pass
else fail "after the commands were read together, asking about each started the word reader $(cat "$LONG/whole.starts-after") times, so a reading was not kept"; fi
# A command that holds the separator itself cannot be told from the next, so nothing of that
# start is kept, and each command is read alone as it always was.
each_compare cut $'echo a\x1eb "$(date)"' 'git push origin "$(date)"'
if cmp -s "$LONG/cut.alone.0" "$LONG/cut.each.0" && cmp -s "$LONG/cut.alone.1" "$LONG/cut.each.1" && [ -s "$LONG/cut.alone.1" ]; then pass
else fail "a command handed over beside one that holds the separator was kept as another reading than the one it gets read alone"; fi
if [ "$(cat "$LONG/cut.starts-after")" = 2 ]; then pass
else fail "after a start whose commands could not be told apart, asking about the two commands started the word reader $(cat "$LONG/cut.starts-after") times, not once for each"; fi
# The reader prints nothing for a command that is only a comment, which ps__read takes for no
# reading of a command holding words. Read among several, it is kept as no reading either.
each_compare note '# only a comment that names git push "$(date)"' 'git push origin "$(date)"'
if grep -q '^rc=1$' "$LONG/note.alone.0" && cmp -s "$LONG/note.alone.0" "$LONG/note.each.0" && cmp -s "$LONG/note.alone.1" "$LONG/note.each.1"; then pass
else fail "a command that is only a comment, read among several to a start, was kept as a reading ([$(tr '\034\035\036\037' '~^|,' < "$LONG/note.each.0")]) where read alone it is none ([$(tr '\034\035\036\037' '~^|,' < "$LONG/note.alone.0")])"; fi
# Two commands the store files under one number are still two readings. The number is worked
# out from the letters and digits of a text, so two commands that differ only in a sign between
# their words share it; and from the two ends of a long text, so two that differ only in the
# middle share it too. Each is read with a start of its own, keeps its own reading, and is found
# again with no start. The store files a text by its number only once many of its length are
# kept, so the bound on a list by length is set to nothing here and every text is filed that way.
key_pad="$(printf '%0150d' 0)"
key_texts=('git push origin topic && echo done' 'git push origin topic || echo done'
  "echo $key_pad; git push origin main; echo $key_pad" "echo $key_pad; git push origin side; echo $key_pad")
(
  PATH="$LONG/bin:$PATH"
  PS__M_LIST=0
  ps__forget; : > "$LONG/starts"; : > "$LONG/key.numbers"
  key_n=0
  for key_t in "${key_texts[@]}"; do
    ps__key "$key_t"; printf '%s\n' "$PS__K" >> "$LONG/key.numbers"
    each_dump "$key_t" > "$LONG/key.first.$key_n"; key_n=$((key_n + 1))
  done
  grep -c start "$LONG/starts" > "$LONG/key.starts-first"
  : > "$LONG/starts"; key_n=0
  for key_t in "${key_texts[@]}"; do each_dump "$key_t" > "$LONG/key.again.$key_n"; key_n=$((key_n + 1)); done
  grep -c start "$LONG/starts" > "$LONG/key.starts-again"
)
if [ "$(sed -n 1p "$LONG/key.numbers")" = "$(sed -n 2p "$LONG/key.numbers")" ] && [ "$(sed -n 3p "$LONG/key.numbers")" = "$(sed -n 4p "$LONG/key.numbers")" ] \
  && [ "$(sed -n 1p "$LONG/key.numbers")" != "$(sed -n 3p "$LONG/key.numbers")" ] && [ "$(grep -c '^[0-9][0-9]*$' "$LONG/key.numbers")" = 4 ]; then pass
else fail "control: the two pairs of commands are not each filed under one number ($(tr '\n' ' ' < "$LONG/key.numbers")), so the rows below hold nothing"; fi
if [ "$(cat "$LONG/key.starts-first")" = 4 ]; then pass
else fail "four commands filed under two numbers were read with $(cat "$LONG/key.starts-first") starts of the word reader, not one for each: one was answered with another's reading"; fi
if [ "$(cat "$LONG/key.starts-again")" = 0 ]; then pass
else fail "asked again, the four commands started the word reader $(cat "$LONG/key.starts-again") times: a reading filed beside another's was not found"; fi
key_holds=('git push origin topic' 'git push origin topic' 'git push origin main' 'git push origin side')
key_n=0
while [ "$key_n" -lt 4 ]; do
  if grep -q '^rc=0' "$LONG/key.first.$key_n" && cmp -s "$LONG/key.first.$key_n" "$LONG/key.again.$key_n" \
    && holds "$(tr '\034\035\036\037' '~^|,' < "$LONG/key.again.$key_n")" "${key_holds[$key_n]}"; then pass
  else fail "command $key_n, filed under a number another command shares, was answered with a reading that is not its own: [$(tr '\034\035\036\037' '~^|,' < "$LONG/key.again.$key_n" | cut -c1-200)]"; fi
  key_n=$((key_n + 1))
done
# A text's number is the same whoever asks and whatever was asked before, letters outside ASCII
# included, or a reading kept would not be found again.
(
  ps__key "$(printf 'echo "caf\303\251" && git push')"; printf '%s\n' "$PS__K" > "$LONG/key.same"
  ps__key 'another text'; ps__key ''; printf '%s\n' "$PS__K" >> "$LONG/key.same"
  ps__key "$(printf 'echo "caf\303\251" && git push')"; printf '%s\n' "$PS__K" >> "$LONG/key.same"
  LC_ALL=C; ps__key 'another text'; ps__key "$(printf 'echo "caf\303\251" && git push')"; printf '%s\n' "$PS__K" >> "$LONG/key.same"
  ps__key 'git push origin topic-1'; printf '%s\n' "$PS__K" >> "$LONG/key.same"
  ps__key 'git push origin topic-2'; printf '%s\n' "$PS__K" >> "$LONG/key.same"
)
if [ "$(sed -n 1p "$LONG/key.same")" = "$(sed -n 3p "$LONG/key.same")" ] && [ "$(sed -n 1p "$LONG/key.same")" = "$(sed -n 4p "$LONG/key.same")" ] \
  && [ "$(sed -n 2p "$LONG/key.same")" = 0 ] && [ "$(sed -n 1p "$LONG/key.same")" != 0 ]; then pass
else fail "one text was filed under different numbers from one asking to the next, or no text at all is not filed under 0: $(tr '\n' ' ' < "$LONG/key.same")"; fi
if [ "$(sed -n 5p "$LONG/key.same")" != "$(sed -n 6p "$LONG/key.same")" ] && [ -n "$(sed -n 6p "$LONG/key.same")" ]; then pass
else fail "two commands of one length that differ in a letter, asked about one after the other, were given one number ($(sed -n 5p "$LONG/key.same")): the second took the first's"; fi

# The reader's own answer for several commands is the answers its read mode gives one at a time.
each_want=""; each_head=""
for each_t in "${each_texts[@]}"; do
  each_one="$(printf '%s' "$each_t" | python3 "$HOOK_DIR/lib/shell-words.py" read; printf '%s' "$?")"
  each_rc="${each_one: -1}"; each_one="${each_one%?}"
  each_cut="${each_one//[!$'\x1e']/}"
  each_head+="${each_head:+ }$each_rc:${#each_cut}"; each_want+="$each_one"
done
each_got="$(printf '%s\x1e' "${each_texts[@]}" | python3 "$HOOK_DIR/lib/shell-words.py" read-each "${#each_texts[@]}"; printf '%s' "$?")"
if [ "$each_got" = "$each_head"$'\x1e'"${each_want}0" ]; then pass
else fail "lib/shell-words.py read-each did not print, for 11 commands, the exit code and count of pieces of each ($each_head) and then what its read mode prints for each"; fi
each_got="$(printf '%s\x1e' 'git push' $'echo a\x1eb' | python3 "$HOOK_DIR/lib/shell-words.py" read-each 2; printf '%s' "$?")"
if [ "$each_got" = 65 ]; then pass
else fail "lib/shell-words.py read-each did not exit 65 printing nothing for two commands that arrive as three: [$(printf '%s' "$each_got" | tr '\034\035\036\037' '~^|,' | cut -c 1-120)]"; fi

# A command that stands alone in a longer text is kept as a reading of its own as well, so a
# question about that one command starts nothing. That reading is one record, in no directory of
# its own, with every field the command has inside the reading it came with: its words, its
# git -C folder, itself from its name on, its assignments, its tool and its wrapper.
alone_text=$'git push origin topic\nX=1 env A=b git -C /tmp/alone commit -m "a b"\nrtk gh pr view 7\necho "$(date)" && bash -c \'git push\'\ngit push origin topic'
(
  . "$HOOK_DIR/lib/merge-target.sh"
  ps__read "$alone_text" || :
  alone_whole=$PS__HIT; alone_n=0; alone_bad=""
  alone_i="${PS__M_FIRST[$alone_whole]}"; alone_end=$((alone_i + PS__M_COUNT[alone_whole]))
  while [ "$alone_i" -lt "$alone_end" ]; do
    if ps__held "${PS__R_TEXT[$alone_i]}" && [ "$PS__HIT" != "$alone_whole" ]; then
      alone_n=$((alone_n + 1)); alone_j="${PS__M_FIRST[$PS__HIT]}"
      [ "${PS__M_COUNT[$PS__HIT]}" = 1 ] && [ "${PS__M_RC[$PS__HIT]}" = 0 ] && [ "$alone_j" -ge "$alone_end" ] \
        && [ -z "${PS__R_DIR[$alone_j]}" ] && [ "${PS__R_TEXT[$alone_j]}" = "${PS__R_TEXT[$alone_i]}" ] \
        && [ "${PS__R_WORDS[$alone_j]}" = "${PS__R_WORDS[$alone_i]}" ] && [ "${PS__R_GITDIR[$alone_j]}" = "${PS__R_GITDIR[$alone_i]}" ] \
        && [ "${PS__R_CMD[$alone_j]}" = "${PS__R_CMD[$alone_i]}" ] && [ "${PS__R_ASSIGNS[$alone_j]}" = "${PS__R_ASSIGNS[$alone_i]}" ] \
        && [ "${PS__R_TOOL[$alone_j]}" = "${PS__R_TOOL[$alone_i]}" ] && [ "${PS__R_WRAP[$alone_j]}" = "${PS__R_WRAP[$alone_i]}" ] \
        && [ "${PS__R_AT[$alone_j]-not copied}" = "${PS__R_AT[$alone_i]-not kept}" ] \
        || alone_bad="$alone_bad ${PS__R_TEXT[$alone_i]} |"
      PS__HIT=$alone_whole
    fi
    alone_i=$((alone_i + 1))
  done
  printf '%s' "$alone_n" > "$LONG/alone.n"; printf '%s' "$alone_bad" > "$LONG/alone.bad"
  [ -n "${PS__R_ASSIGNS[$((alone_end - PS__M_COUNT[alone_whole] + 1))]}" ] && [ -n "${PS__R_GITDIR[$((alone_end - PS__M_COUNT[alone_whole] + 1))]}" ]
  printf '%s' "$?" > "$LONG/alone.filled"
)
if [ "$(cat "$LONG/alone.n")" -ge 3 ] && [ "$(cat "$LONG/alone.filled")" = 0 ]; then pass
else fail "control: a text of five lines kept $(cat "$LONG/alone.n") of its commands as readings of their own, fewer than 3, or its second command has no assignment and no git -C folder to tell fields apart by, so the row below compares too little"; fi
if [ -z "$(cat "$LONG/alone.bad")" ]; then pass
else fail "a command kept as a reading of its own does not hold the fields it has in the reading it came with:$(cat "$LONG/alone.bad")"; fi

echo "merge-script-route: a long script is not copied once for each command it holds (#3772)"

# The bash 3.2 this Mac runs copies a function's arguments each time that function calls
# another, so a function that holds a whole script as an argument and calls one for each of the
# script's commands copies the script once a command: four times the bytes for twice the lines.
# Counted for the gate's whole question, by a DEBUG trap that notes what the function it is in
# holds as arguments and, each time a command runs one function deeper than the one before it
# in the same shell, writes those bytes in units of 256. The script holds the two shapes the
# walks differ for, a push written out and a push inside a substitution, on alternate lines.
args_trap='args_now="$*"; if [ "${#FUNCNAME[@]}" -gt "$args_depth" ] && [ "$BASH_SUBSHELL" -eq "$args_shell" ]; then printf "%*s" "$((args_held / 256))" "" >&9; fi; args_depth=${#FUNCNAME[@]}; args_shell=$BASH_SUBSHELL; args_held=${#args_now}'
args_callee() { :; }
args_caller() { args_callee; }
args_steps() {  # $1 = how many lines, or known for the control ; prints the units written
  local n=0
  if [ "$1" != known ]; then
    while [ "$n" -lt "$1" ]; do
      printf 'git push origin topic-%05d\n' "$n"
      printf 'out="$(answer "$gate" "git push origin topic-%05d")"\n' "$((n + 1))"
      n=$((n + 2))
    done > "$COST/repo/scripts/args-$1.sh"
  fi
  : > "$LONG/args-$1"
  (
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
    args_rc=0; args_depth=${#FUNCNAME[@]}; args_shell=$BASH_SUBSHELL; args_held=0
    args_known="$(printf '%2560s' '')"
    set -T; trap "$args_trap" DEBUG
    if [ "$1" = known ]; then args_caller "$args_known"
    else mt_is_pr_merge "bash scripts/args-$1.sh" "$COST/repo" || args_rc=$?; fi
    trap - DEBUG
    printf '%s' "$args_rc" > "$LONG/args-$1.rc"
  ) 9>> "$LONG/args-$1"
  wc -c < "$LONG/args-$1" | tr -d ' '
}
args_few_lines=150
args_many_lines=$((args_few_lines * 2))
args_known_units="$(args_steps known)"
args_few="$(args_steps "$args_few_lines")"
args_many="$(args_steps "$args_many_lines")"
if [ "$args_known_units" -eq 10 ]; then pass
else fail "control: one call made from a function holding 2560 bytes of arguments was counted as $args_known_units units of 256 bytes, not 10, so the trap does not count what a caller holds"; fi
if [ "$(cat "$LONG/args-$args_few_lines.rc")$(cat "$LONG/args-$args_many_lines.rc")" = 11 ]; then pass
else fail "control: the scripts of $args_few_lines and $args_many_lines lines that push topic branches were not both read as no merge (rc $(cat "$LONG/args-$args_few_lines.rc") and $(cat "$LONG/args-$args_many_lines.rc")), so the counts below are not of their reading"; fi
if [ "$args_few" -gt 0 ]; then pass
else fail "control: asking about a script of $args_few_lines lines counted no call made from a function holding 256 bytes or more of arguments, so the row below compares nothing"; fi
if [ "$((args_many * 2))" -le "$((args_few * 5))" ]; then pass
else fail "asking about a script of $args_many_lines lines copied $args_many units of 256 bytes of arguments for the functions it called where one of $args_few_lines lines copied $args_few: more than two and a half times the bytes for twice the lines, so the script is copied once for each command it holds"; fi

echo "merge-script-route: a script twice as long costs about twice the processor time to read (#3772)"

# Processor time, where the rows above count work: what one command costs can grow with what is
# already kept while the count of commands stays in step with the lines, and only a clock sees
# that. The clock is the shell's own, the user and system time of a subshell and of everything it
# started and waited for (the times builtin), so a loaded machine's waiting is not in it. Each
# size is taken three times, the sizes in turn so both see the same load, and the medians are
# compared.
cpu_ms() {  # $1 = a file ; writes the milliseconds of processor time this shell and its children have used
  local u s cu cs t r ms=0
  # In this shell, never a substitution or a pipe: a subshell would print its own times.
  times > "$1.times"
  { read -r u s; read -r cu cs; } < "$1.times"
  for t in "$u" "$s" "$cu" "$cs"; do
    r="${t#*m}"; r="${r%s}"
    ms=$((ms + 10#${t%%m*} * 60000 + 10#${r%%[.,]*} * 1000 + 10#${r#*[.,]}))
  done
  printf '%s' "$ms" > "$1"
}
median_of() {  # $@ = numbers ; prints the middle one
  local one
  local -a sorted=()
  while IFS= read -r one; do sorted[${#sorted[@]}]="$one"; done <<< "$(printf '%s\n' "$@" | sort -n)"
  printf '%s\n' "${sorted[$(( ($# - 1) / 2 ))]}"
}

# Keeping one reading (ps__read), for the suite's own shape. The whole of a gate's question is too
# slow to ask of a script long enough to show this, so the keeping is timed alone, where the cost
# was: every record of a reading is kept in lists that hold every record kept before it, and a
# list that is walked for each record added costs four times as much for twice the lines.
# The bound stands between what a store that keeps in step with the lines costs for twice the
# lines and what one that walks its lists does, clear of the spread of both on a loaded machine.
keep_lines() {  # $1 = how many lines ; prints a script of the suite's shape
  local n=0
  while [ "$n" -lt "$1" ]; do
    printf 'out="$(answer "$gate" "git push origin topic-%05d")"\n' "$n"
    n=$((n + 1))
  done
  printf 'git push origin topic\n'
}
keep_cost() {  # $1 = the text ; prints the processor milliseconds one keeping of it cost
  (
    ps__forget
    ps__read "$1"; printf '%s %s' "$?" "${#PS__R_TEXT[@]}" > "$LONG/keep-cost.read"
    cpu_ms "$LONG/keep-cost.ms"
  )
  cat "$LONG/keep-cost.ms"
}
keep_few_lines=2000
keep_many_lines=$((keep_few_lines * 2))
# Prints the row's medians and their ratio as a SUITE-NOTE, which the runner shows on a pass as on
# a fail, so the spread of the ratio on CI can be read from passing runs too (#5043). Returns 0
# when the larger script cost no more than 2.4 times the smaller; the line only reports, rounded.
keep_verdict() {  # $1 = the median of the larger script, $2 = of the smaller, in ms
  local r=$((($1 * 200 / $2 + 1) / 2))
  printf 'SUITE-NOTE cpu-ratio %s/%s: %s.%02d (limit 2.4, medians %s %s)\n' \
    "$keep_many_lines" "$keep_few_lines" "$((r / 100))" "$((r % 100))" "$1" "$2"
  [ "$(($1 * 10))" -le "$(($2 * 24))" ]
}
# The verdict's line, read on two forced pairs of medians, one each side of the limit: the line
# says the ratio and both medians whichever way the row goes, and only the side decides.
verdict_line="$(keep_verdict 2500 1000)"; verdict_rc=$?
if [ "$verdict_rc" -ne 0 ] && [ "$verdict_line" = "SUITE-NOTE cpu-ratio $keep_many_lines/$keep_few_lines: 2.50 (limit 2.4, medians 2500 1000)" ]; then pass
else fail "control: medians of 2500 and 1000 ms gave exit $verdict_rc and the line [$verdict_line], not a fail with the line naming 2.50 and both medians"; fi
verdict_line="$(keep_verdict 2000 1000)"; verdict_rc=$?
if [ "$verdict_rc" -eq 0 ] && [ "$verdict_line" = "SUITE-NOTE cpu-ratio $keep_many_lines/$keep_few_lines: 2.00 (limit 2.4, medians 2000 1000)" ]; then pass
else fail "control: medians of 2000 and 1000 ms gave exit $verdict_rc and the line [$verdict_line], not a pass with the line naming 2.00 and both medians"; fi
keep_few_text="$(keep_lines "$keep_few_lines")"
keep_many_text="$(keep_lines "$keep_many_lines")"
keep_few_all=(); keep_many_all=()
for keep_sample in 1 2 3; do
  keep_few_all[${#keep_few_all[@]}]="$(keep_cost "$keep_few_text")"
  keep_many_all[${#keep_many_all[@]}]="$(keep_cost "$keep_many_text")"
done
keep_few="$(median_of "${keep_few_all[@]}")"
keep_many="$(median_of "${keep_many_all[@]}")"
read -r keep_rc keep_records < "$LONG/keep-cost.read"
if [ "$keep_rc" = 0 ] && [ "$keep_records" -gt "$keep_many_lines" ]; then pass
else fail "control: reading a script of $keep_many_lines lines gave exit $keep_rc and $keep_records records, so the times below are not of its keeping"; fi
if [ "$keep_few" -gt 100 ]; then pass
else fail "control: keeping a reading of $keep_few_lines lines measured $keep_few ms of processor time, too little to be the keeping, so the clock read nothing"; fi
if keep_verdict "$keep_many" "$keep_few"; then pass
else fail "keeping one reading of a script of $keep_many_lines lines cost $keep_many ms of processor time where one of $keep_few_lines lines cost $keep_few (medians of ${keep_many_all[*]} and ${keep_few_all[*]}): more than 2.4 times the cost for twice the lines"; fi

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

echo "  $passed passed, $failed failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
