#!/usr/bin/env bash
# Tests for the merge routes no gate could read (claude-config#3772): a merge the command builds in
# a variable, and one sent to GitHub's API with curl or wget. Each is a merge to the shared reader
# (lib/merge-target.sh), whose pull request nothing can name, so every gate refuses it by the path it
# already has for an API merge it cannot name (mt_api_merge_untold).
#
# Run: bash ~/.claude/hooks/test-merge-routes.sh
#
# First the reader's answers, asked of the library itself. Then a real gate, block-red-merge.sh,
# handed each route as a hook payload in a throwaway folder whose stand in gh says pull request 7
# is red: the plain merge of it is refused first, as the control, or a route passed below would
# prove nothing (L248). Last, every merge gate the hooks block registers, handed a curl merge and a
# wget merge whose addresses are held in variables and GraphQL documents sent from a file, and, as
# controls it must let through, a GraphQL query written in the command and a read of an address.

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mt-routes.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
# The refused sign ins a gate could record are this suite's own, never this Mac's (claude-config#1626).
export MT_SIGNIN_LEDGER_DIR="$WORK/ledger"
# shellcheck source=lib/merge-target.sh
. "$HOOK_DIR/lib/merge-target.sh"
# shellcheck source=lib/merge-first-words.sh
. "$HOOK_DIR/lib/merge-first-words.sh"

passed=0
failed=0
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }
pass() { passed=$((passed + 1)); }
holds() { case "$1" in *"$2"*) return 0 ;; *) return 1 ;; esac; }

# The hook payload a gate would be handed for a command, for the first filter, which reads its raw
# text: a backslash, a double quote and a line break written as JSON writes them.
payload_of() {  # $1 = command
  local c="${1//\\/\\\\}"
  c="${c//\"/\\\"}"
  printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}' "${c//$'\n'/\\n}"
}
# A route no gate can judge: a merge to both questions, untold, with a sentence naming the route.
# And the filter every gate asks first sends it on: a form the reader refuses and the filter drops
# is refused by no gate.
unread() {  # $1 = command, $2 = a word the sentence must hold, $3 = what
  if ! mfw_may_merge "$(payload_of "$1")"; then fail "$3: the first filter drops it before any gate loads the reader: $1"; return; fi
  if ! mt_is_pr_merge "$1"; then fail "$3: mt_is_pr_merge did not read it as a merge: $1"; return; fi
  if ! mt_runs_merge "$1"; then fail "$3: mt_runs_merge did not read it as a merge: $1"; return; fi
  if ! mt_api_merge_untold "$1"; then fail "$3: mt_api_merge_untold let it through as a merge it can name: $1"; return; fi
  if [ "$MT_API_ROUTE" != untold ]; then fail "$3: the route was [$MT_API_ROUTE], not untold: $1"; return; fi
  if holds "$MT_API_WHY" "$2"; then pass; else fail "$3: the sentence does not say [$2]: $MT_API_WHY"; fi
}
# No merge at all.
nomerge() {  # $1 = command, $2 = what
  if mt_is_pr_merge "$1" || mt_runs_merge "$1"; then fail "$2: read as a merge: $1"; return; fi
  if mt_api_merge_untold "$1"; then fail "$2: refused as a merge nothing can name: $1"; else pass; fi
}
# A merge the gates can name, as before: never untold.
named() {  # $1 = command, $2 = the pull request, $3 = what
  if ! mt_runs_merge "$1"; then fail "$3: no longer read as a merge: $1"; return; fi
  if mt_api_merge_untold "$1"; then fail "$3: now refused as a merge nothing can name ($MT_API_WHY): $1"; return; fi
  if [ "$(mt_pr_number "$1")" = "$2" ]; then pass; else fail "$3: wanted pull request [$2], got [$(mt_pr_number "$1")]: $1"; fi
}

echo "merge-routes: a merge built in a variable (#3772)"

# The program in a variable the command sets, or one it never sets.
unread 'X=gh; $X pr merge 7 --squash' 'variable' "the program in a variable the command sets"
unread 'X=gh; "$X" pr merge 7' 'variable' "the same variable quoted"
unread 'X=gh; ${X} pr merge 7' 'variable' "the same variable in braces"
unread 'export GH=gh; $GH pr merge 7' 'variable' "the program in an exported variable"
unread '$GH pr merge 7 --squash' 'variable' "the program in a variable the command never sets"
unread 'GH=/opt/homebrew/bin/gh; $GH api -X PUT repos/acme/widget/pulls/7/merge' 'variable' "an API merge through a program in a variable"
unread '$(command -v gh) pr merge 7' 'variable' "the program from a substitution"
unread 'if true; then $GH pr merge 7; fi' 'variable' "the program in a variable inside an if"
# The whole merge in a variable.
unread 'CMD="gh pr merge 7 --squash"; $CMD' 'variable' "the whole merge in a variable the command sets"
unread "CMD='gh pr merge 7 --squash'; \$CMD" 'variable' "the same in single quotes"
unread 'CMD="gh pr merge 7 --squash"; eval "$CMD"' 'variable' "the whole merge in a variable, through eval"
unread 'CMD="gh pr merge 7 --squash"; bash -c "$CMD"' 'variable' "the whole merge in a variable, through bash -c"
unread 'CMD="echo hello"; CMD="gh pr merge 7"; $CMD' 'variable' "a variable set twice, the second time to a merge"
unread 'CMD="gh pr merge 7"; [ -n "$DRY" ] && CMD="echo skipped"; $CMD' 'variable' "a variable set twice, the first time to a merge"
# gh's own words in a variable.
unread 'M=merge; gh pr $M 7 --squash' 'variable' "the action in a variable the command sets"
unread 'gh pr $ACTION 7 && echo merged' 'variable' "the action in a variable the command never sets, in a command that names a merge"
unread 'for a in view merge; do gh pr $a 7; done' 'variable' "the action in a loop variable"
unread 'S=pr; gh $S merge 7' 'variable' "the subcommand in a variable the command sets"
unread 'gh $SUB merge 7' 'variable' "the subcommand in a variable the command never sets"
unread 'A=(pr merge 7 --squash); gh "${A[@]}"' 'variable' "the whole of gh's words in an array"
unread 'g() { gh "$@"; }; g pr merge 7' 'variable' "the whole of gh's words handed on by a function"
# More than one name the command sets, each filled in.
unread 'X=gh && Y=pr && $X $Y merge 7' 'variable' "the program and the subcommand in two variables the command sets"
unread 'X=gh; M=merge; "$X" pr "$M" 7' 'variable' "the program and the action in two variables the command sets"
unread 'S=pr; M=merge; gh $S $M 7' 'variable' "the subcommand and the action in two variables the command sets"
unread 'X=echo; X=gh; Y=view; Y=pr; $X $Y merge 7' 'variable' "two variables each set twice, one pairing a merge"
# A name set in front of the command that runs it.
unread "CMD=\"gh pr merge 7\" bash -c '\$CMD'" 'variable' "the whole merge in an assignment in front of bash -c"
unread "X=gh bash -c '\$X pr merge 7'" 'variable' "the program in an assignment in front of bash -c"
# A name the command sets, inside a gh api endpoint.
unread 'E=merge; gh api -X PUT repos/acme/widget/pulls/7/$E' 'variable' "the end of a gh api endpoint in a variable the command sets"
unread 'P=repos/acme/widget/pulls/7/merge; gh api -X PUT "$P" # merge' 'variable' "a gh api endpoint in a variable the command sets"
# The whole merge in an array.
unread 'A=(gh pr merge 7 --squash); "${A[@]}"' 'variable' "the whole merge in an array"
unread 'A=(gh pr merge 7); ${A[*]}' 'variable' "the whole merge in an array, joined"
unread 'A=(gh); A+=(pr merge 7); "${A[@]}"' 'variable' "the whole merge in an array, added to after it is set"
unread 'N=7; gh api -X PUT repos/acme/widget/pulls/$N/merge' 'variable' "the number in a gh api merge endpoint in a variable the command sets"
unread 'CMD="gh pr"; CMD+=" merge 7"; $CMD' 'variable' "the whole merge in a variable, added to after it is set"
unread 'N=7; CMD="gh pr merge $N"; $CMD' 'variable' "the whole merge in a variable whose value holds another the command sets"
unread 'V=merge; CMD="gh pr $V 7"; bash -c "$CMD"' 'variable' "the same through bash -c, the action in the inner variable"
# A merge the plain reading already has is still that reading's, whatever its other words hold.
for w in 'N=7; gh pr merge $N --squash' 'B=main; gh pr merge 7 --squash --subject "$B"' 'S=abc1234; gh api -X PUT repos/acme/widget/pulls/7/merge -f sha=$S'; do
  if mt_runs_merge "$w" && ! mt_api_merge_untold "$w"; then pass; else
    fail "a gh pr merge with a word in a variable the command sets became a merge through a variable ($MT_API_WHY): $w"
  fi
done
# A value given after its use does not take the place of the reading with gh.
unread '$X pr merge 7; X=echo' 'variable' "a program variable set only after its use"

# Controls: a variable that is not the merge, and merges every gate could already name.
nomerge 'X=echo; $X pr merge 7' "a variable set to a program that merges nothing"
nomerge 'CMD="gh pr view 7"; $CMD # then merge it' "a variable holding a view"
nomerge 'M=view; gh pr $M 7 --json mergeable' "an action variable set to view"
nomerge 'S=issue; gh $S list --search merge' "a subcommand variable set to issue"
nomerge 'X=gh && Y=pr && $X $Y view 7 # merge later' "two variables that make a view"
nomerge 'X=echo; Y=pr; $X $Y merge 7' "two variables, the program one that merges nothing"
nomerge "CMD=\"gh pr view 7\" bash -c '\$CMD' # merge" "a view in an assignment in front of bash -c"
nomerge 'E=commits; gh api repos/acme/widget/pulls/7/$E # not the merge' "a gh api endpoint ending in a variable set to something else"
nomerge 'A=(echo pr merge 7); "${A[@]}"' "an array whose program merges nothing"
nomerge 'A=(gh pr view 7); A+=(--json mergeable); "${A[@]}"' "an array that makes a view, added to"
nomerge 'echo "X=gh; \$X pr merge 7"' "the route only written in an echo"
nomerge 'git merge-base HEAD origin/main; $EDITOR notes.txt' "a variable program beside a git merge-base"
nomerge 'gh pr view "$N" --json mergeable' "a view whose number is a variable"
nomerge '$PY tools/other.py --merge-base x' "a variable interpreter running a script that is no merge tool"
# The limit, written down: a command whose words name no merge anywhere is read by no gate, so a
# variable nothing in it sets is not refused for what it might hold.
nomerge 'gh pr $ACTION 7' "an action variable in a command that names no merge anywhere"
nomerge '$CMD' "a whole command in a variable the command never sets"
# And a program a substitution gives a name that also has a plain value: only the plain value is
# read in the program's place.
nomerge 'X=echo; X=$(command -v gh); $X pr merge 7' "a program variable given a plain value and a substitution"
# A name given more values than the fillings read is kept with one value past that number: every
# reading of it is refused as unread from there on, so more would only be carried. No answer
# shows it, so the row reads what the walk kept.
many_values=""; k=0
while [ "$k" -lt $((MT_HTTP_FILLINGS + 8)) ]; do many_values+="X=v$k; "; k=$((k + 1)); done
mt__unread_route_walk "${many_values}echo \$X" || :
if [ "${#MT__HV_NAMES[@]}" -eq $((MT_HTTP_FILLINGS + 1)) ]; then pass
else fail "a name given $((MT_HTTP_FILLINGS + 8)) values was kept with ${#MT__HV_NAMES[@]} of them, not one past the $MT_HTTP_FILLINGS the fillings read"; fi
named 'gh pr merge 7 --squash' 7 "the plain merge"
named 'GH_TOKEN=$(gh auth token -u someone) gh pr merge 7 --squash' 7 "the merge as one of the accounts"
named 'eval gh pr merge 7' 7 "the merge through eval, written out"
named 'gh api -X PUT repos/acme/widget/pulls/7/merge' 7 "the API merge"
if mt_runs_merge '$PY tools/wait_for_checks.py 7 --merge' && ! mt_api_merge_untold '$PY tools/wait_for_checks.py 7 --merge'; then pass; else
  fail "a repo's own merge tool run by a variable interpreter (#584) is still its own route, never untold"
fi
if mt_is_pr_merge '$PY tools/wait_for_checks.py 7 --merge'; then
  fail "a repo's own merge tool run by a variable interpreter became a direct merge, which block-red-merge.sh refuses in favour of that tool"
else pass; fi
# The same tool with the interpreter SET in the command is the same route, never a different one:
# refused as a merge through a variable, it would be the tool block-red-merge.sh sends people to,
# refused by block-red-merge.sh (L109).
for w in 'PY=python3; $PY tools/wait_for_checks.py 7 --merge' 'PY=venv/bin/python; "$PY" tools/wait_for_checks.py 7 --merge'; do
  if mt_runs_merge "$w" && ! mt_api_merge_untold "$w" && ! mt_is_pr_merge "$w"; then pass; else
    fail "a repo's own merge tool run by an interpreter the command sets in a variable is no longer its own route: $w"
  fi
done
# The tool itself in a variable is read by nothing as written, so it is the variable route.
unread 'W=./scripts/merge-when-green.sh; $W 7' 'variable' "a repo's own merge tool held in a variable"

echo "merge-routes: a merge sent with curl or wget (#3772)"

unread 'curl -X PUT -H "Authorization: Bearer $(gh auth token)" https://api.github.com/repos/acme/widget/pulls/7/merge' 'curl' "curl PUT to the merge endpoint"
unread 'curl -s --request PUT https://api.github.com/repos/acme/widget/pulls/7/merge -d "{\"merge_method\":\"squash\"}"' 'curl' "curl --request PUT with a body"
unread 'curl -sXPUT https://api.github.com/repos/acme/widget/pulls/7/merge' 'curl' "curl with the method glued to its flags"
unread 'curl --request=PUT https://api.github.com/repos/acme/widget/pulls/7/merge' 'curl' "curl --request=PUT"
unread 'curl -d "{}" https://api.github.com/repos/acme/widget/pulls/7/merge' 'curl' "curl with a body and no method, which is no GET"
unread 'curl -X "$METHOD" https://api.github.com/repos/acme/widget/pulls/7/merge' 'curl' "curl with the method in a variable"
unread 'curl -X PUT "$API/repos/$REPO/pulls/$N/merge"' 'curl' "curl PUT to a merge endpoint spelled with variables"
unread 'curl -X PUT https://ghe.example.com/api/v3/repos/acme/widget/pulls/7/merge' 'curl' "curl PUT to another host's merge endpoint"
unread '/usr/bin/curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge' 'curl' "curl by its path"
unread 'env TOKEN=x curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge' 'curl' "curl behind env"
unread 'curl -s -X POST https://api.github.com/graphql -d "{\"query\":\"mutation { mergePullRequest(input: {pullRequestId: \\\"PR_x\\\"}) { clientMutationId } }\"}"' 'curl' "curl sending the merge mutation"
unread 'curl -s https://api.github.com/graphql -d "{\"query\":\"mutation { enablePullRequestAutoMerge(input: {pullRequestId: \\\"PR_x\\\"}) { clientMutationId } }\"}"' 'curl' "curl sending the auto merge mutation"
unread 'curl -s https://api.github.com/graphql -d "{\"query\":\"mutation { enqueuePullRequest(input: {pullRequestId: \\\"PR_x\\\"}) { clientMutationId } }\"}"' 'curl' "curl sending the merge queue mutation"
unread 'curl -s https://api.github.com/graphql --data @merge-query.json' 'curl' "curl sending GitHub a GraphQL document from a file named for a merge"
# A document in a file holds the merge's words, so the command need not: none of these spells merge.
unread 'curl -X POST https://api.github.com/graphql -d @body.json' 'curl' "curl sending GitHub a GraphQL document from a file, in a command that spells no merge"
unread 'curl -s https://api.github.com/graphql --data-binary @q.graphql' 'curl' "the same with --data-binary"
unread 'curl https://api.github.com/graphql --json @body.json' 'curl' "the same with --json"
unread 'G=https://api.github.com/graphql; curl -s "$G" --data @body.json' 'curl' "the same to a GraphQL address held in a variable"
unread 'curl -X POST https://api.github.com/graphql -d@Xbody.json' 'curl' "a document from a file glued to its flag, the file's name holding a capital X"
unread 'curl -sd@Xbody.json https://api.github.com/graphql' 'curl' "the same in a cluster of short flags"
unread 'curl -X POST -T body.json https://api.github.com/graphql' 'curl' "curl uploading a file to a GraphQL address"
unread 'curl -Tbody.json https://api.github.com/graphql' 'curl' "the same with the file glued to its flag"
unread 'curl --upload-file body.json https://api.github.com/graphql' 'curl' "the same by its long flag"
unread 'curl --upload-file=body.json https://api.github.com/graphql' 'curl' "the same by its long flag and an equals sign"
unread 'curl -X POST https://api.github.com/graphql/ -d @body.json' 'curl' "a document from a file sent to a GraphQL address with a slash after it"
unread 'curl -d@Xbody.json https://api.github.com/repos/acme/widget/pulls/7/merge' 'curl' "a body glued to its flag, its name holding a capital X, sent to the merge endpoint"
unread 'wget --post-file=body.json https://api.github.com/graphql' 'wget' "wget posting a file to a GraphQL address"
unread 'wget --body-file body.json --method=POST https://api.github.com/graphql' 'wget' "wget sending a file as the body to a GraphQL address"
# A merge endpoint whose number nothing here can fill in is still a merge endpoint.
unread 'curl -X PUT https://api.github.com/repos/acme/widget/pulls/$(gh pr view --json number -q .number)/merge' 'pr view' "curl PUT to a merge endpoint whose number is a substitution, unquoted"
unread 'curl -X PUT "https://api.github.com/repos/acme/widget/pulls/$(gh pr view --json number -q .number)/merge"' 'curl' "the same address in quotes"
unread 'gh api -X PUT repos/acme/widget/pulls/$N/merge' '$N' "gh api PUT to a merge endpoint whose number is a variable the command never sets"
unread 'gh api -X PUT "repos/acme/widget/pulls/${N}/merge"' '${N}' "the same in braces, in quotes"
unread 'gh api --method PUT repos/acme/widget/pulls/$(gh pr view --json number -q .number)/merge' 'pr view' "gh api PUT to a merge endpoint whose number is a substitution"
unread 'gh api repos/acme/widget/pulls/$N/merge -f merge_method=squash' '$N' "the same endpoint with a field and no method, which gh sends as POST"
# What follows the endpoint in the address and cannot be read as a different path leaves it the
# endpoint: a slash and nothing, or a variable nothing here fills in, which may hold nothing.
unread 'curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge/' 'curl' "curl PUT to the merge endpoint with a slash after it"
unread 'curl -X PUT "https://api.github.com/repos/acme/widget/pulls/7/merge/?sha=abc"' 'curl' "the same with a query after the slash"
unread 'curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge$Q' 'curl' "curl PUT to the merge endpoint followed by a variable the command never sets"
unread 'curl -X PUT "https://api.github.com/repos/acme/widget/pulls/7/merge${Q}"' 'curl' "the same variable in braces, in quotes"
unread 'curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge/$Q' 'curl' "the same variable after a slash"
unread 'curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge$(cat query.txt)' 'curl' "the endpoint followed by a substitution"
unread 'wget --method=PUT https://api.github.com/repos/acme/widget/pulls/7/merge/' 'wget' "wget PUT to the merge endpoint with a slash after it"
# A query or a fragment straight after the endpoint leaves it the endpoint.
unread 'curl -X PUT "https://api.github.com/repos/acme/widget/pulls/7/merge?sha=abc"' 'curl' "curl PUT to the merge endpoint followed by a query"
unread 'curl -X PUT "https://api.github.com/repos/acme/widget/pulls/7/merge#top"' 'curl' "curl PUT to the merge endpoint followed by a fragment"
# Only GET and HEAD are known to read the endpoint, so any other method written out is refused.
unread 'curl -X POST https://api.github.com/repos/acme/widget/pulls/7/merge' 'curl' "curl POST to the merge endpoint"
unread 'curl -s --request PATCH https://api.github.com/repos/acme/widget/pulls/7/merge' 'curl' "curl PATCH to the merge endpoint"
unread 'curl -X DELETE https://api.github.com/repos/acme/widget/pulls/7/merge' 'curl' "curl DELETE to the merge endpoint"
unread 'wget --method=POST https://api.github.com/repos/acme/widget/pulls/7/merge' 'wget' "wget POST to the merge endpoint"
unread 'wget --method=PUT https://api.github.com/repos/acme/widget/pulls/7/merge' 'wget' "wget --method=PUT"
unread 'wget --post-data "{}" https://api.github.com/repos/acme/widget/pulls/7/merge' 'wget' "wget with a body"
unread 'gh pr view 7; curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge' 'curl' "a curl merge after a view"
unread 'gh pr merge 7 --squash; curl -X PUT https://api.github.com/repos/acme/widget/pulls/8/merge' 'curl' "a curl merge beside a merge the gates can name"

nomerge 'curl -s https://api.github.com/repos/acme/widget/pulls/7/merge' "curl reading whether a pull request is merged"
nomerge 'curl -s -X GET https://api.github.com/repos/acme/widget/pulls/7/merge' "curl with GET written out"
nomerge 'curl -sI https://api.github.com/repos/acme/widget/pulls/7/merge' "curl asking for the headers only"
nomerge 'curl -s -H "Accept: application/json" https://api.github.com/repos/acme/widget/pulls/7/merge -o merged.json' "curl reading it into a file"
nomerge 'curl -s https://api.github.com/repos/acme/widget/pulls/7/merge/' "curl reading it with a slash after the endpoint"
nomerge 'curl -s https://api.github.com/repos/acme/widget/pulls/7/merge$Q' "curl reading it with a variable after the endpoint"
nomerge 'curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge/notes' "curl PUT to a longer path that only starts like the endpoint"
nomerge 'curl -X POST https://api.github.com/repos/acme/widget/pulls/7/merged-by -d "{}"' "curl posting to a path whose last word only starts with merge"
nomerge 'curl -s -X POST https://example.com/hooks/merge-done -d "{}"' "curl posting to an address that only says merge"
nomerge 'curl -s https://api.github.com/repos/acme/widget/pulls/7 | jq .mergeable' "curl reading a pull request, with jq naming mergeable"
nomerge 'curl -s -X POST https://api.github.com/graphql -d "{\"query\":\"query { viewer { login } }\"}" # before the merge' "curl sending a query beside the word merge"
nomerge 'echo "curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge"' "the curl merge only written in an echo"
nomerge 'wget -q https://api.github.com/repos/acme/widget/pulls/7/merge' "wget reading whether a pull request is merged"
# wget's -T is how long to wait, never a body: only curl's -T uploads a file.
nomerge 'wget -T 10 https://api.github.com/repos/acme/widget/pulls/7/merge' "wget reading it with a time limit"
nomerge 'wget -qT 10 https://api.github.com/repos/acme/widget/pulls/7/merge' "wget reading it, the time limit last in a cluster of short flags"
nomerge 'wget -qT10 https://api.github.com/repos/acme/widget/pulls/7/merge' "wget reading it, the time limit glued to its flag"
nomerge 'wget -T 10 https://api.github.com/graphql' "wget reading a GraphQL address with a time limit"
unread 'wget -T 10 --post-data "{}" https://api.github.com/repos/acme/widget/pulls/7/merge' 'wget' "wget with a time limit and a body"
unread 'wget -qT 10 --method=PUT https://api.github.com/repos/acme/widget/pulls/7/merge' 'wget' "wget with a time limit in a cluster and --method=PUT"
unread 'wget -T 10 --post-file=body.json https://api.github.com/graphql' 'wget' "wget with a time limit posting a file to a GraphQL address"
unread 'curl -sT body.json https://api.github.com/repos/acme/widget/pulls/7/merge' 'curl' "curl uploading a file to the merge endpoint, -T in a cluster of short flags"
nomerge 'curl -s -X POST https://api.github.com/graphql -d "{\"query\":\"query { viewer { login } }\"}"' "curl sending a query written in the command, which spells no merge"
nomerge 'curl -s https://example.com/graphql-docs -o @body.json' "curl reading a page whose address only says graphql"
nomerge 'curl -Gd@Xq.json https://api.github.com/repos/acme/widget/pulls/7/merge' "curl told to GET, its query from a file whose name holds a capital X, reading the merge endpoint"
nomerge 'gh api repos/acme/widget/pulls/$N/merge' "gh api reading whether a pull request is merged, its number in a variable"
nomerge 'curl -s https://api.github.com/repos/acme/widget/pulls/$(gh pr view --json number -q .number)/merge' "curl reading the same, its number from a substitution"
nomerge 'gh api -X POST repos/acme/widget/pulls/7/comments -f body="$NOTE before the /merge"' "a comment whose body holds a variable and ends like the endpoint"
# Unquoted, so the command with everything between pulls/ and /merge taken for the number would
# read as a merge.
nomerge 'gh api -X POST repos/acme/widget/pulls/7/comments -f body=$NOTE/merge' "a comment whose unquoted body is a variable and then /merge"

echo "merge-routes: curl or wget with its words held in a variable the command sets (#3772)"

EP='https://api.github.com/repos/acme/widget/pulls/7/merge'
unread "U=$EP; curl -X PUT \"\$U\"" 'curl' "curl PUT to an address held in a variable"
unread "U=$EP; curl -X PUT \${U}" 'curl' "the same variable in braces, unquoted"
unread "U=\"$EP\"; curl -sXPUT \"\$U\"" 'curl' "the address set in quotes"
unread "export U=$EP; curl -X PUT \"\$U\"" 'curl' "the address in an exported variable"
unread "U=$EP; wget --method=PUT \"\$U\"" 'wget' "wget PUT to an address held in a variable"
unread "U=$EP; curl -d '{}' \"\$U\"" 'curl' "a body and no method, to an address held in a variable"
unread 'H=https://api.github.com/repos/acme/widget; P=pulls/7/merge; curl -X PUT "$H/$P"' 'curl' "the address split across two variables"
unread 'H=https://api.github.com; U="$H/repos/acme/widget/pulls/7/merge"; curl -X PUT "$U"' 'curl' "the address in a variable whose value holds another"
unread 'P=/pulls/7/merge; U="https://api.github.com/repos/acme/widget$P"; curl -X PUT "$U"' 'curl' "the end of the address two variables deep"
unread "M=PUT; curl -X \"\$M\" $EP" 'curl' "the method in a variable the command sets"
unread "M=PUT; U=$EP; curl -X \"\$M\" \"\$U\"" 'curl' "the method and the address each in a variable"
unread "OPTS='-X PUT'; U=$EP; curl \$OPTS \"\$U\"" 'curl' "the method flag and its value in one unquoted variable"
unread "ARGS='-s -X PUT $EP'; curl \$ARGS" 'curl' "every word of the request in one unquoted variable"
unread "ARGS=(-X PUT \"$EP\"); curl \"\${ARGS[@]}\"" 'curl' "every word of the request in an array"
unread 'F=@merge-query.json; curl -s https://api.github.com/graphql --data "$F"' 'curl' "a GraphQL document from a file whose name is in a variable"
unread 'G=https://api.github.com/graphql; curl -s "$G" --data @merge-query.json' 'curl' "a document from a file sent to a GraphQL address held in a variable"
unread 'Q="mutation { mergePullRequest(input: {pullRequestId: PR_x}) { clientMutationId } }"; curl -s https://api.github.com/graphql -d "{\"query\":\"$Q\"}"' 'curl' "the merge mutation held in a variable"
unread "U=https://example.com/status; U=$EP; curl -X PUT \"\$U\"" 'curl' "an address set twice, the second time to the merge endpoint"
unread "U=$EP; [ -n \"\$DRY\" ] && U=https://example.com/status; curl -X PUT \"\$U\"" 'curl' "an address set twice, the first time to the merge endpoint"
unread "put() { curl -X PUT \"\$U\"; }; U=$EP; put" 'curl' "an address set after the function that sends it"
# The client itself in a variable is the variable route, read with a client in the variable's place.
unread "C=curl; \$C -X PUT $EP" 'variable' "the client in a variable the command sets"
unread "\$CURL -X PUT $EP" 'variable' "the client in a variable the command never sets"
unread "\$(command -v curl) -X PUT $EP" 'variable' "the client from a substitution"
unread "C=curl; U=$EP; \$C -X PUT \"\$U\"" 'variable' "the client and the address each in a variable"
# More values than are filled in: refused, never passed unread.
unread 'A=1; A=2; A=3; A=4; A=5; B=1; B=2; B=3; B=4; curl -X POST "https://example.com/$A/$B" # then merge' 'curl' "a request built from more values than the reader fills in"

nomerge "U=$EP; curl -s \"\$U\"" "curl reading whether a pull request is merged, the address in a variable"
nomerge "U=$EP; curl -s -X GET \"\$U\"" "the same with GET written out"
nomerge "M=GET; U=$EP; curl -X \"\$M\" \"\$U\"" "the same with GET in a variable"
nomerge "U=$EP; echo \"\$U\"" "the merge endpoint in a variable no client is sent to"
nomerge 'U=https://example.com/hooks/merge-done; curl -X POST "$U" -d "{}"' "curl posting to a variable address that only says merge"
nomerge 'U=https://api.github.com/repos/acme/widget/pulls/7; curl -s "$U" | jq .mergeable' "curl reading a pull request whose address is in a variable"
nomerge "ARGS='-X PUT $EP'; curl \"\$ARGS\"" "every word of a request in one quoted variable, which curl is handed as a single word"
nomerge 'D="see /pulls/7/merge"; curl -X POST https://example.com/hook -d "$D"' "a body in a variable whose text ends like the merge endpoint"
nomerge 'A=1; A=2; B=1; B=2; curl -X POST "https://example.com/$A/$B" # then merge' "a request built from four values, none of them a merge"
# The edge of what is filled in: as many values of one name as the reader fills in are all read,
# and one more is refused.
most=""; n=1
while [ "$n" -le "$MT_HTTP_FILLINGS" ]; do most="${most}A=$n; "; n=$((n + 1)); done
nomerge "${most}curl -X POST \"https://example.com/\$A\" # then merge" "a request built from as many values of one name as the reader fills in, none of them a merge"
unread "${most}A=$n; curl -X POST \"https://example.com/\$A\" # then merge" 'curl' "a request built from one more value of one name than the reader fills in"
unread "A=https://example.com/status; ${most}A=$EP; curl -X PUT \"\$A\"" 'curl' "the merge endpoint as the last of more values than the reader fills in"
nomerge "C=curl; \$C -s $EP" "a client in a variable reading whether a pull request is merged"
nomerge "\$CURL -s $EP" "a client in a variable the command never sets, reading the same"
nomerge "\$PY tools/fetch.py $EP" "a variable interpreter handed the merge endpoint as a word"

echo "merge-routes: both routes with nothing able to read the command (#3772)"

# With no python3 nothing can cut the command into its words, and the reader falls back to a crude
# cut at every separator, which may see more merges than are there. What it refuses is what the
# rows below measure, no more. They hand no session directory, so no file a command names is
# read here: test-merge-script-route.sh and test-merge-push-route-suite-run.sh hold those rows.
# The tools the library needs are linked into a bare directory, as test-merge-target-address.sh does, so
# nothing else on this machine's PATH can answer for python3.
NOPY="$WORK/nopy"; mkdir -p "$NOPY"
for t in bash sh git grep sed awk tr cat cut head dirname basename env uname mkdir mv rm; do
  p="$(command -v "$t" 2>/dev/null)"; [ -n "$p" ] && ln -s "$p" "$NOPY/$t" 2>/dev/null
done
# The premise, asserted: a bare directory that still reaches a python3 measures nothing below.
if PATH="$NOPY" "$NOPY/bash" -c 'command -v python3 >/dev/null 2>&1'; then
  fail "the bare directory still reaches a python3, so nothing here measures its absence"
else pass; fi
nopy_answer() {  # $1 = command ; prints "untold <the sentence>" or "passed"
  PATH="$NOPY" "$NOPY/bash" -c '. "$1"
    if mt_is_pr_merge "$2" && mt_runs_merge "$2" && mt_api_merge_untold "$2" && [ "$MT_API_ROUTE" = untold ]; then
      printf "untold %s" "$MT_API_WHY"
    else printf passed; fi' _ "$HOOK_DIR/lib/merge-target.sh" "$1" 2>&1
}
nopy_unread() {  # $1 = command, $2 = a word the sentence must hold, $3 = what
  local out; out="$(nopy_answer "$1")"
  case "$out" in
    "untold "*"$2"*) pass ;;
    *) fail "with no python3, $3 was not refused as a merge nothing can name: $1: $out" ;;
  esac
}
nopy_nomerge() {  # $1 = command, $2 = what
  local out; out="$(nopy_answer "$1")"
  if [ "$out" = passed ]; then pass; else fail "with no python3, $2 was refused as a merge: $1: $out"; fi
}
# python3 on PATH and lib/shell-words.py gone is the same crude reading, asked in a shell of its own
# so the reader's path is this row's alone.
noreader_answer() {  # $1 = command ; prints "untold <the sentence>" or "passed"
  ( PS_SHELL_WORDS="$WORK/no-such-reader.py"; ps__forget
    if mt_is_pr_merge "$1" && mt_runs_merge "$1" && mt_api_merge_untold "$1" && [ "$MT_API_ROUTE" = untold ]; then
      printf 'untold %s' "$MT_API_WHY"
    else printf passed; fi ) 2>&1
}
out="$(noreader_answer 'curl -X POST https://api.github.com/graphql -d @body.json')"
case "$out" in "untold "*curl*) pass ;; *) fail "with lib/shell-words.py missing, curl sending a GraphQL document from a file was not refused: $out" ;; esac
out="$(noreader_answer 'curl -s -X POST https://api.github.com/graphql -d "{\"query\":\"query { viewer { login } }\"}"')"
if [ "$out" = passed ]; then pass; else fail "with lib/shell-words.py missing, curl sending a query written in the command was refused: $out"; fi
out="$(noreader_answer 'curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge')"
case "$out" in "untold "*curl*) pass ;; *) fail "control: with lib/shell-words.py missing, curl PUT to the merge endpoint was not refused, so the rows above measure no missing reader: $out" ;; esac
nopy_unread 'X=gh; $X pr merge 7 --squash' 'variable' "the program in a variable"
nopy_unread 'curl -X POST https://api.github.com/graphql -d @body.json' 'curl' "curl sending a GraphQL document from a file"
nopy_unread 'curl -X POST https://api.github.com/graphql -d@Xbody.json' 'curl' "curl sending a GraphQL document from a file glued to its flag"
nopy_unread 'wget --post-file=body.json https://api.github.com/graphql' 'wget' "wget posting a file to a GraphQL address"
nopy_unread 'curl -X POST -T body.json https://api.github.com/graphql' 'curl' "curl uploading a file to a GraphQL address"
nopy_unread 'env TOKEN=x curl --upload-file body.json https://api.github.com/graphql' 'curl' "curl behind env uploading a file to a GraphQL address"
nopy_unread 'G=https://api.github.com/graphql; curl -s "$G" --data @body.json' 'curl' "a document from a file sent to a GraphQL address held in a variable"
nopy_nomerge 'curl -s -X POST https://api.github.com/graphql -d "{\"query\":\"query { viewer { login } }\"}"' "curl sending a query written in the command"
nopy_nomerge 'curl -sXPOST https://api.github.com/graphql -d "{\"query\":\"query { viewer { login } }\"}"' "curl sending a query written in the command, the method glued to its flag"
nopy_nomerge 'curl -s https://example.com/graphql-docs -o page.html' "curl reading a page whose address only says graphql"
nopy_nomerge 'rg -n graphql src/ && curl -s https://example.com/status' "a search for the word graphql beside a curl that sends no file"
nopy_unread 'curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge' 'curl' "curl PUT to the merge endpoint"
nopy_unread 'wget --method=PUT https://api.github.com/repos/acme/widget/pulls/7/merge' 'wget' "wget --method=PUT"
# The client behind a runner is the same client, so the crude reading must find its name at any
# word of the command, never only the first.
nopy_unread 'env TOKEN=x curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge' 'curl' "curl behind env"
nopy_unread 'sudo /usr/bin/curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge' 'curl' "curl by its path behind sudo"
nopy_unread 'command wget --post-data "{}" https://api.github.com/repos/acme/widget/pulls/7/merge' 'wget' "wget behind command"
nopy_unread 'gh pr view 7 && nohup curl -s -X POST https://api.github.com/graphql -d "{\"query\":\"mutation { mergePullRequest(input: {pullRequestId: \\\"PR_x\\\"}) { clientMutationId } }\"}"' 'curl' "curl behind nohup sending the merge mutation"
# No method is read there, so a GET of the merge endpoint is refused too: more, never fewer.
nopy_unread 'curl -s https://api.github.com/repos/acme/widget/pulls/7/merge' 'curl' "curl reading the merge endpoint, whose method the crude reading cannot see,"
nopy_nomerge 'curl -s -X POST https://example.com/hooks/merge-done -d "{}"' "curl posting to an address that only says merge"
nopy_nomerge 'env TOKEN=x curl -s https://api.github.com/repos/acme/widget/pulls/7 | jq .mergeable' "curl behind env reading a pull request"
nopy_nomerge 'X=echo; $X the merge is done' "a variable program whose words are no merge"
# The client's words held in a variable are filled in there too.
nopy_unread "U=$EP; curl -X PUT \"\$U\"" 'curl' "curl PUT to an address held in a variable"
nopy_unread "export U=\"$EP\"; sudo curl -X PUT \${U}" 'curl' "curl behind sudo, the address in an exported variable"
nopy_unread 'H=https://api.github.com/repos/acme/widget; P=pulls/7/merge; wget --method=PUT "$H/$P"' 'wget' "wget to an address split across two variables"
nopy_unread 'P=/pulls/7/merge; U="https://api.github.com/repos/acme/widget$P"; curl -X PUT "$U"' 'curl' "the end of the address two variables deep"
nopy_unread "put() { curl -X PUT \"\$U\"; }; U=$EP; put" 'curl' "an address set after the function that sends it"
nopy_unread "C=curl; \$C -X PUT $EP" 'variable' "the client in a variable the command sets"
nopy_unread "\$CURL -X PUT $EP" 'variable' "the client in a variable the command never sets"
nopy_unread 'X=gh && Y=pr && $X $Y merge 7' 'variable' "the program and the subcommand in two variables the command sets"
nopy_unread 'S=pr; M=merge; gh $S $M 7' 'variable' "the subcommand and the action in two variables the command sets"
nopy_unread 'E=merge; gh api -X PUT repos/acme/widget/pulls/7/$E' 'variable' "the end of a gh api endpoint in a variable the command sets"
nopy_nomerge 'X=echo; Y=pr; $X $Y merge 7' "two variables, the program one that merges nothing"
# A merge the plain reading has is a merge to that reading, never one nothing can name.
nopy_nomerge 'N=7; gh pr merge $N --squash' "a plain merge whose number is a variable the command sets, read as a merge nothing can name,"
nopy_nomerge 'X=gh && Y=pr && $X $Y view 7 && echo merged' "two variables that make a view"
nopy_nomerge '$EDITOR notes.txt; echo "merge when green"' "a variable program whose words hold no merge endpoint"
nopy_nomerge 'U=https://api.github.com/repos/acme/widget/pulls/7; curl -s "$U" | jq .mergeable' "curl reading a pull request whose address is in a variable"
nopy_nomerge 'U=https://example.com/hooks/merge-done; curl -X POST "$U" -d "{}"' "curl posting to a variable address that only says merge"
nopy_nomerge "U=$EP; echo \"\$U\"" "the merge endpoint in a variable no client is sent to"

echo "merge-routes: each route at a real gate, block-red-merge.sh (#3772)"

mkdir -p "$WORK/repo/.git" "$WORK/bin"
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
gate() {  # $1 = command ; prints the gate's output
  printf '{"tool_input":{"command":%s},"cwd":%s}' \
    "$(printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
    "$(printf '%s' "$WORK/repo" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
    | (cd "$WORK/repo" && PATH="$WORK/bin:$PATH" bash "$HOOK_DIR/block-red-merge.sh" 2>&1)
}
denied() { local re='"permissionDecision": *"deny"'; [[ "$1" =~ $re ]]; }

out="$(gate 'gh pr merge 7 --squash')"
if denied "$out" && holds "$out" "is not green"; then pass; else fail "control: the plain merge of the red pull request was not refused as red: $out"; fi
out="$(gate 'gh pr view 7 --json mergeable')"
if denied "$out"; then fail "control: a view was refused: $out"; else pass; fi

for w in 'X=gh; $X pr merge 7 --squash' 'CMD="gh pr merge 7 --squash"; $CMD' 'M=merge; gh pr $M 7 --squash'; do
  out="$(gate "$w")"
  if denied "$out" && holds "$out" "variable"; then pass; else fail "the gate let through a merge built in a variable: $w: $out"; fi
done
for w in 'curl -X PUT -H "Authorization: Bearer $(gh auth token)" https://api.github.com/repos/acme/widget/pulls/7/merge' \
         'curl -s -X POST https://api.github.com/graphql -d "{\"query\":\"mutation { mergePullRequest(input: {pullRequestId: \\\"PR_x\\\"}) { clientMutationId } }\"}"'; do
  out="$(gate "$w")"
  if denied "$out" && holds "$out" "curl"; then pass; else fail "the gate let through a merge sent with curl: $w: $out"; fi
done
for w in 'X=echo; $X pr merge 7' 'curl -s https://api.github.com/repos/acme/widget/pulls/7/merge'; do
  out="$(gate "$w")"
  if denied "$out"; then fail "control: the gate refused a command that merges nothing: $w: $out"; else pass; fi
done

echo "merge-routes: curl or wget to a merge address held in variables, and a GraphQL document sent from a file, at every merge gate the hooks block registers (#3772)"

json() { printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'; }
mkdir -p "$WORK/userhome"
gate_at() {  # $1 = the gate's file, $2 = command ; prints its output, then a line with its exit code
  local out rc
  out="$(printf '{"tool_name":"Bash","tool_input":{"command":%s},"cwd":%s}' "$(json "$2")" "$(json "$WORK/repo")" \
    | (cd "$WORK/repo" && HOME="$WORK/userhome" PATH="$WORK/bin:$PATH" bash "$HOOK_DIR/$1" 2>&1))"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
refused() { denied "$1" || holds "$1" "exit=2"; }
# Listed from the hooks block, never by hand (L96): every hook on Bash that asks the reader whether
# the command merges.
. "$HOOK_DIR/lib/settings-file.sh"
SETTINGS_FILE="$(hook_settings_file "$HOOK_DIR/..")"
. "$HOOK_DIR/lib/merge-gates.sh"
merge_gates="$(mg_gate_files "$SETTINGS_FILE" "$HOOK_DIR")"
# The changelog gate asks for this Mac's dev update registry before it asks which pull request a
# merge names, and the scratch home holds none, so its refusal of a merge is the registry's. It is
# a refusal only a merge reaches, as the read of the same address shows on the row after.
as_http_merge() { refused "$1" && { holds "$1" "with $2" || holds "$1" "dev update registry"; }; }
gate_count=0
while IFS= read -r h; do
  [ -n "$h" ] || continue
  gate_count=$((gate_count + 1))
  out="$(gate_at "$h" "U=$EP; curl -X PUT \"\$U\"")"
  if as_http_merge "$out" curl; then pass; else fail "$h let through a curl merge whose address is held in a variable: $out"; fi
  out="$(gate_at "$h" 'H=https://api.github.com/repos/acme/widget; P=pulls/7/merge; wget --method=PUT "$H/$P"')"
  if as_http_merge "$out" wget; then pass; else fail "$h let through a wget merge whose address is split across two variables: $out"; fi
  # A command that spells no merge: the gate's own first filter has to send it on.
  out="$(gate_at "$h" 'curl -X POST https://api.github.com/graphql -d @body.json')"
  if as_http_merge "$out" curl; then pass; else fail "$h let through a GraphQL document sent from a file by a command that spells no merge: $out"; fi
  out="$(gate_at "$h" 'curl -X POST https://api.github.com/graphql -d@Xbody.json')"
  if as_http_merge "$out" curl; then pass; else fail "$h let through a GraphQL document from a file glued to its flag: $out"; fi
  out="$(gate_at "$h" 'curl -X POST -T body.json https://api.github.com/graphql')"
  if as_http_merge "$out" curl; then pass; else fail "$h let through a file uploaded to a GraphQL address: $out"; fi
  out="$(gate_at "$h" 'curl -s -X POST https://api.github.com/graphql -d "{\"query\":\"query { viewer { login } }\"}"')"
  if refused "$out"; then fail "control: $h refused a GraphQL query written in the command: $out"; else pass; fi
  out="$(gate_at "$h" "U=$EP; curl -s \"\$U\"")"
  if refused "$out"; then fail "control: $h refused a read of an address held in a variable: $out"; else pass; fi
  # A command that holds api and a flag as a word is sent on by the first filter (#4650), and the
  # gate lets it run.
  for w in "rm -f src/api/tmp.log" "curl -X POST https://example.com/api/v1/things -d '{}'" \
    "grep -iF api notes.txt" "kubectl logs -f deploy/api" "tail -f logs/api.log" \
    'gh api -X PATCH "repos/$R/pulls/$N" -f base=main' "gh api repos/acme/widget/issues/7/comments -f body=hello"; do
    out="$(gate_at "$h" "$w")"
    if refused "$out"; then fail "#4650 $h refused a command that holds api and a flag as a word and merges nothing: $w: $out"; else pass; fi
  done
done <<< "$merge_gates"
case "$merge_gates" in *block-red-merge.sh*) pass ;; *) fail "control: the hooks block lists no block-red-merge.sh as a merge gate: [$merge_gates]" ;; esac
if [ "$gate_count" -ge 2 ]; then pass; else fail "control: fewer than two merge gates were found to ask, so the rows above are about one gate: [$merge_gates]"; fi

echo "  $passed passed, $failed failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
