#!/usr/bin/env bash
# Tests for lib/automode_environment.py (claude-config#5337), the command that writes a Mac's
# repository lines in autoMode.environment from that Mac's own project list and GitHub.
#
# The Mac is invented (automode-environment-fixtures/fixture.sh): a throwaway home, checkouts made
# with git init, a stand in gh answering from a file and a stand in claude. Nothing reaches GitHub
# and no real settings file is read.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/automode-environment-fixtures/fixture.sh"

pass=0; fail=0
check(){ if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
same(){ if [ "$2" = "$3" ]; then check "$1" ok; else check "$1" "expected [$2], got [$3]"; fi; }
has(){ case "$3" in *"$2"*) check "$1" ok ;; *) check "$1" "no [$2] in [${3:0:1500}]" ;; esac; }
lacks(){ case "$3" in *"$2"*) check "$1" "unexpected [$2] in [${3:0:1500}]" ;; *) check "$1" ok ;; esac; }

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/automode-environment-test.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}") echo "test-automode-environment: refusing to run: throwaway directory came back as '$TMPROOT'." >&2; exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

gen() { ae_run python3 "$AE_GEN" "$@"; }
list() { gen --list 2>/dev/null; }
labeled() { # labeled <list json> <label prefix>   -> the first entry starting with **<prefix>
  printf '%s' "$1" | python3 -c '
import json, sys
for e in json.load(sys.stdin):
    if e.startswith("**" + sys.argv[1]):
        print(e)
        break' "$2"
}
sha() { shasum "$1" | cut -d' ' -f1; }

# ---------------------------------------------------------------------------
# Showing: the diff is printed, with the id a save needs, and nothing is saved.
# ---------------------------------------------------------------------------
ae_fixture "$TMPROOT/show"
before="$(sha "$AE_SETTINGS")"
out="$(gen 2>&1)"; code=$?
same "showing the diff exits 0" 0 "$code"
has "the diff takes out an old line" '-**Source control**: example-org/alpha only' "$out"
has "and puts in a line for a repository" '+**Trusted repo: example-org/alpha** (private)' "$out"
has "it says nothing was saved" "Nothing was saved" "$out"
[ -n "$(ae_id "$out")" ] && check "and gives the id a save needs" ok || check "and gives the id a save needs" "no --yes id in: ${out:0:1500}"
same "showing changes no byte of the settings file" "$before" "$(sha "$AE_SETTINGS")"
ls "$AE_STATE"/settings-before-* > /dev/null 2>&1 \
  && check "and keeps no copy, since it saved nothing" "a copy was written" \
  || check "and keeps no copy, since it saved nothing" ok
has "a project that is no GitHub checkout is said, not passed over" "Apps/NoOrigin" "$out"

# ---------------------------------------------------------------------------
# The list it builds.
# ---------------------------------------------------------------------------
asked="$(ae_calls)"
L="$(list)"
same "one call to GitHub for these five repositories" 1 "$(( $(ae_calls) - asked ))"
same "the built in lines come first" '$defaults' "$(printf '%s' "$L" | python3 -c 'import json,sys; print(json.load(sys.stdin)[0])')"
same "a list of twelve lines" 12 "$(printf '%s' "$L" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')"
has "a line this Mac wrote by hand is kept word for word" '"**Org-specific CLIs**: None configured"' "$L"
lacks "a line that is word for word a built in line is dropped" 'built in line one' "$L"
lacks "a line this Mac's file says to drop is dropped" '## Environment' "$L"
has "a line this Mac's file words is written as worded" '"**Cloud provider(s)**: Example Cloud, by hand"' "$L"
same "the visibility line names each repository under what GitHub says it is" \
  "**Repository visibility**: read from GitHub on 2026-12-17. PUBLIC: other-org/beta. PRIVATE: example-org/alpha, example-org/two-words, example-org/old (archived, read only), example-org/extra. For any repository not named here the built in Repository visibility entry above applies unchanged." \
  "$(labeled "$L" "Repository visibility")"
has "the source control line lists every repository" \
  "these GitHub repositories and their origin remotes only: example-org/alpha, example-org/two-words, other-org/beta, example-org/old, example-org/extra." \
  "$(labeled "$L" "Source control")"
has "and names the owners no whole organization of which is trusted" "another repository under example-org or other-org is inside the boundary only when a session started in it." \
  "$(labeled "$L" "Source control")"
has "the branches line gives the default branch they share" "main is the default branch of every repository on the Source control line" \
  "$(labeled "$L" "Default / protected branches")"
lacks "the old trusted repos line, with its paths, is replaced" "alpha.git" "$(labeled "$L" "Trusted repos**")"

same "two rulesets, one a team may bypass: the rules, the bypass and the tag ruleset" \
  "**Trusted repo: example-org/alpha** (private): Alpha, an invented app. Checkout $AE_HOME/Apps/Alpha. Default branch main, protected by two active rulesets: changes land only through a pull request, 3 required status checks must pass, and force pushes and deletion of main are blocked, with no bypass. A pull request also needs 1 code owner approval unless it is merged by the alpha-approvers team, whose only member is sam-example, the account sessions on this Mac run as. That bypass covers the approval only, never the checks. Another ruleset lets only the alpha-approvers team create, move or delete tags named v*." \
  "$(labeled "$L" "Trusted repo: example-org/alpha")"
same "one ruleset with no bypass, a folder with a space, and what the project list says of it" \
  "**Trusted repo: example-org/two-words** (private): Second invented app, with a space in its folder. Checkout $AE_HOME/Apps/Two Words. Default branch main, protected by one active ruleset with no bypass: changes land only through a pull request (0 approvals required) and 1 required status check must pass. That protection does not block force pushes or deletion of main." \
  "$(labeled "$L" "Trusted repo: example-org/two-words")"
same "a public repository with nothing on its default branch" \
  "**Trusted repo: other-org/beta** (PUBLIC): the public one. Checkout $AE_HOME/Apps/Beta. This repository is public, so anything written to it is published: only its own work goes there, and no work repository's name, path, code or commit id, and no business figure or customer data, goes into its commits, issues or pull requests. Default branch main. GitHub has no ruleset or branch protection on it, so nothing on the server stops a direct push or a force push to main." \
  "$(labeled "$L" "Trusted repo: other-org/beta")"
same "an archived repository" \
  "**Trusted repo: example-org/old** (private): retired. Checkout $AE_HOME/Apps/Old. Default branch main. The repository is archived on GitHub, so it is read only and nothing can be pushed to it." \
  "$(labeled "$L" "Trusted repo: example-org/old")"
same "a bypass GitHub will not describe is never written as no bypass" \
  "**Trusted repo: example-org/extra** (private): Checkout $AE_HOME/Apps/Extra. Default branch main, protected by one active ruleset. A ruleset that an actor GitHub does not show this account may bypass sets these rules: 1 required status check must pass and force pushes and deletion of main are blocked." \
  "$(labeled "$L" "Trusted repo: example-org/extra")"
lacks "a ruleset that is not enforced, or is for another branch, is left out" "signed" "$L"
lacks "no line for a folder that is no checkout" "NoOrigin" "$L"

# Every ruleset on the default branch is read, whichever GitHub lists first: a line written from
# the first alone would say no approval is needed where a later ruleset asks for one.
approval_ruleset='{"enforcement": "ACTIVE", "target": "BRANCH",
  "conditions": {"refName": {"include": ["refs/heads/main"], "exclude": []}},
  "bypassActors": {"totalCount": len(BYPASS), "nodes": BYPASS},
  "rules": {"totalCount": 1, "nodes": [{"type": "PULL_REQUEST", "parameters": {"__typename": "PullRequestParameters",
    "requiredApprovingReviewCount": 1, "requireCodeOwnerReview": True}}]}}'
own_team='[{"bypassMode": "PULL_REQUEST", "organizationAdmin": False, "repositoryRoleName": None, "deployKey": False,
  "actor": {"__typename": "Team", "slug": "alpha-approvers", "members": {"totalCount": 1, "nodes": [{"login": "sam-example"}]}}}]'
second_asks="**Trusted repo: example-org/two-words** (private): Second invented app, with a space in its folder. Checkout $AE_HOME/Apps/Two Words. Default branch main, protected by two active rulesets: changes land only through a pull request and 1 required status check must pass, with no bypass. A pull request also needs 1 code owner approval unless it is merged by the alpha-approvers team, whose only member is sam-example, the account sessions on this Mac run as. That bypass covers the approval only, never the check. That protection does not block force pushes or deletion of main."
ae_github "
BYPASS = $own_team
sets = repos['example-org/two-words']['rulesets']
sets['nodes'].append($approval_ruleset)
sets['totalCount'] += 1"
L2="$(list)"
same "two rulesets where only the second asks for an approval: the line says the approval" "$second_asks" \
  "$(labeled "$L2" "Trusted repo: example-org/two-words")"
lacks "and never that no approval is required" "0 approvals required" "$(labeled "$L2" "Trusted repo: example-org/two-words")"
ae_github "repos['example-org/two-words']['rulesets']['nodes'].reverse()"
same "the same line when GitHub lists that ruleset first" "$second_asks" \
  "$(labeled "$(list)" "Trusted repo: example-org/two-words")"
ae_github "
sets = repos['example-org/two-words']['rulesets']
for one in sets['nodes']:
    one['bypassActors'] = {'totalCount': 0, 'nodes': []}
sets['nodes'].reverse()"
same "a second ruleset nobody may bypass: the approval is part of what main requires" \
  "**Trusted repo: example-org/two-words** (private): Second invented app, with a space in its folder. Checkout $AE_HOME/Apps/Two Words. Default branch main, protected by two active rulesets with no bypass: changes land only through a pull request with 1 code owner approval and 1 required status check must pass. That protection does not block force pushes or deletion of main." \
  "$(labeled "$(list)" "Trusted repo: example-org/two-words")"

# ---------------------------------------------------------------------------
# Saving: only with the id of the diff that was shown.
# ---------------------------------------------------------------------------
ae_fixture "$TMPROOT/save"
cp "$AE_SETTINGS" "$TMPROOT/save/original.json"
before="$(sha "$AE_SETTINGS")"
out="$(gen --yes 000000000000 2>&1)"; code=$?
[ "$code" -ne 0 ] && check "a save with an id that is not the shown diff's is refused" ok \
  || check "a save with an id that is not the shown diff's is refused" "exit 0: ${out:0:600}"
same "and changes nothing" "$before" "$(sha "$AE_SETTINGS")"
out="$(gen --yes 2>&1)"; code=$?
[ "$code" -ne 0 ] && check "a save with no id is refused" ok || check "a save with no id is refused" "exit 0: ${out:0:600}"
same "and changes nothing either" "$before" "$(sha "$AE_SETTINGS")"

shown="$(gen 2>&1)"
out="$(gen --yes "$(ae_id "$shown")" 2>&1)"; code=$?
same "a save with the shown diff's id exits 0" 0 "$code"
has "and says it saved" "Saved" "$out"
copy=""
for before_copy in "$AE_STATE"/settings-before-*.local.json; do
  if [ -e "$before_copy" ]; then copy="$before_copy"; break; fi
done
[ -n "$copy" ] && cmp -s "$copy" "$TMPROOT/save/original.json" \
  && check "a copy of the file as it was is kept first" ok \
  || check "a copy of the file as it was is kept first" "no copy equal to the original under $AE_STATE"
has "the save says where the copy is" "$copy" "$out"
# Read outside the substitution: bash 3.2 refuses a heredoc holding a quote inside one.
IFS= read -r -d '' outside_py <<'EOF' || true
import json, sys
old, new = open(sys.argv[1]).read(), open(sys.argv[2]).read()
a, b = old.index('"environment": ['), new.index('"environment": [')
za, zb = old.index("]", old.index("Org-specific")), new.index("]", new.index("Org-specific"))
print("same" if old[:a] == new[:b] and old[za:] == new[zb:] else "differs")
print("list" if json.loads(new)["autoMode"]["environment"][0] == "$defaults" else "nolist")
EOF
outside="$(python3 -c "$outside_py" "$TMPROOT/save/original.json" "$AE_SETTINGS" </dev/null)"
same "every byte outside the one list is as it was, and the list is the new one" "same list" "$(printf '%s' "$outside" | tr '\n' ' ' | sed 's/ $//')"
out="$(gen 2>&1)"; code=$?
has "run again, it has nothing to change" "Nothing to change" "$out"
same "and exits 0" 0 "$code"
out="$(AE_NOW_IS=$((AE_NOW + 2 * 86400)) gen 2>&1)"
has "a later day with the same answers from GitHub is still nothing to change" "Nothing to change" "$out"

# ---------------------------------------------------------------------------
# The open choices come from this Mac's own file.
# ---------------------------------------------------------------------------
ae_fixture "$TMPROOT/choices"
before="$(sha "$AE_SETTINGS")"
python3 - "$AE_INPUTS" <<'EOF'
import json, sys
d = json.load(open(sys.argv[1]))
del d["own_approval_bypass"]
json.dump(d, open(sys.argv[1], "w"))
EOF
out="$(gen 2>&1)"; code=$?
same "with the bypass choice not recorded, it stops" 2 "$code"
has "naming the choice to record" "own_approval_bypass" "$out"
lacks "and builds no diff" "+**Trusted repo" "$out"
python3 - "$AE_INPUTS" <<'EOF'
import json, sys
d = json.load(open(sys.argv[1]))
d["own_approval_bypass"] = "leave out"
d["leave_out"] = ["~/Apps/Old"]
d["also_repositories"] = []
json.dump(d, open(sys.argv[1], "w"))
EOF
L="$(list)"
has "told to leave the bypass out, the approval is stated" "A pull request also needs 1 code owner approval." "$(labeled "$L" "Trusted repo: example-org/alpha")"
lacks "and the bypass is not" "unless it is merged" "$(labeled "$L" "Trusted repo: example-org/alpha")"
lacks "a project this Mac's file leaves out gets no line" "example-org/old" "$L"
lacks "a repository no longer added gets no line" "example-org/extra" "$L"
printf '{"own_approval_bypass": "say", "own_aproval_bypass": "say"}\n' > "$AE_INPUTS"
out="$(gen 2>&1)"; code=$?
same "a key this Mac's file misspells is refused, not ignored" 2 "$code"
has "naming the key" "own_aproval_bypass" "$out"
same "none of which changed the settings file" "$before" "$(sha "$AE_SETTINGS")"

# ---------------------------------------------------------------------------
# GitHub could not be read: no line is built from an answer it did not give.
# ---------------------------------------------------------------------------
ae_fixture "$TMPROOT/unread"
before="$(sha "$AE_SETTINGS")"
: > "$AE_GH_DIR/down"
out="$(gen 2>&1)"; code=$?
same "with GitHub unreachable it exits 3" 3 "$code"
has "saying it could not read" "could not read" "$out"
lacks "never that a line is wrong" "wrong" "$out"
lacks "and building no line" "Trusted repo: example-org" "$out"
rm -f "$AE_GH_DIR/down"
ae_github 'del repos["example-org/two-words"]'
out="$(gen 2>&1)"; code=$?
same "with one repository GitHub would not answer for it exits 3" 3 "$code"
has "naming the repository it could not read" "example-org/two-words" "$out"
lacks "and building no line for the rest either" "+**Trusted repo" "$out"
same "neither changed the settings file" "$before" "$(sha "$AE_SETTINGS")"

# Through the allowance helper: an answer that leaves the allowance under the floor stops the next
# read, so the second batch is never asked and the whole reading is one that could not be made.
ae_fixture "$TMPROOT/floor"
AE_ENV=("GHA_FAKE_ALLOWANCE=graphql 100" AUTOMODE_ENV_BATCH=2)
asked="$(ae_calls)"
out="$(gen 2>&1)"; code=$?
AE_ENV=()
same "under the allowance floor the read stops and it exits 3" 3 "$code"
has "saying it could not read" "could not read" "$out"
same "after one call, with the rest never asked" 1 "$(( $(ae_calls) - asked ))"

# ---------------------------------------------------------------------------
# A result that cannot be trusted is refused.
# ---------------------------------------------------------------------------
ae_fixture "$TMPROOT/refuse"
printf '{"autoMode": {"environment": ["$defaults"\n' > "$AE_SETTINGS"
before="$(sha "$AE_SETTINGS")"
out="$(gen 2>&1)"; code=$?
same "a settings file that does not parse is refused" 2 "$code"
same "and left as it was" "$before" "$(sha "$AE_SETTINGS")"
# Two autoMode keys: a parser keeps the last, so replacing the first would leave the list in use
# unchanged while the file looked corrected.
printf '{"autoMode": {"environment": ["one"]}, "autoMode": {"environment": ["**Trusted repos**: two"]}}\n' > "$AE_SETTINGS"
before="$(sha "$AE_SETTINGS")"
shown="$(gen 2>&1)"
out="$(gen --yes "$(ae_id "$shown")" 2>&1)"; code=$?
[ "$code" -ne 0 ] && check "a save whose result would not be the list that was shown is refused" ok \
  || check "a save whose result would not be the list that was shown is refused" "exit 0: ${out:0:600}"
same "and the file is left as it was" "$before" "$(sha "$AE_SETTINGS")"
printf '{"permissions": {"deny": []}}\n' > "$AE_SETTINGS"
out="$(gen 2>&1)"; code=$?
same "a Mac with no autoMode.environment list is not given one" 0 "$code"
has "and is told so" "no autoMode.environment list" "$out"

# ---------------------------------------------------------------------------
# The daily read: the record the session start check reads.
# ---------------------------------------------------------------------------
ae_fixture "$TMPROOT/read"
before="$(sha "$AE_SETTINGS")"
mkdir -p "$AE_STATE"; : > "$AE_STATE/read.in-progress"
out="$(gen --read --mark "$AE_STATE/read.in-progress" 2>&1)"; code=$?
same "a read that reaches GitHub exits 0" 0 "$code"
[ -s "$AE_STATE/reading.local.json" ] && check "and keeps what GitHub said" ok || check "and keeps what GitHub said" "no reading under $AE_STATE"
same "and records a try that worked" "True" "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["ok"])' "$AE_STATE/attempt.local.json" 2>&1)"
[ ! -e "$AE_STATE/read.in-progress" ] && check "and clears its in progress mark" ok || check "and clears its in progress mark" "the mark is still there"
same "the read changes no byte of the settings file" "$before" "$(sha "$AE_SETTINGS")"
kept="$(sha "$AE_STATE/reading.local.json")"
: > "$AE_GH_DIR/down"
out="$(gen --read 2>&1)"; code=$?
same "a read that cannot reach GitHub exits 3" 3 "$code"
has "saying it could not read" "could not read" "$out"
same "the last good reading is kept" "$kept" "$(sha "$AE_STATE/reading.local.json")"
same "and the try is recorded as one that failed" "False" "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["ok"])' "$AE_STATE/attempt.local.json" 2>&1)"

# ---------------------------------------------------------------------------
# What a line may claim. Where the read cannot show that the account is held to a rule, the line
# never says it is: a part GitHub did not show is written as not shown, or no line is built.
# ---------------------------------------------------------------------------
two_words() { labeled "$(list)" "Trusted repo: example-org/two-words"; }
set_inputs() { # set_inputs <python statements with d, this Mac's choices, in scope>
  python3 - "$AE_INPUTS" "$1" <<'EOF'
import json, sys
d = json.load(open(sys.argv[1]))
exec(sys.argv[2])
json.dump(d, open(sys.argv[1], "w"))
EOF
}
one_ruleset() { # one_ruleset <rules as Python> <bypassActors as Python>: two-words' only ruleset
  ae_github "
repos['example-org/two-words']['rulesets'] = {'totalCount': 1, 'nodes': [{'source': {'__typename': 'Repository'}, 'enforcement': 'ACTIVE', 'target': 'BRANCH',
  'conditions': {'refName': {'include': ['refs/heads/main'], 'exclude': []}},
  'bypassActors': $2, 'rules': {'totalCount': len($1), 'nodes': $1}}]}"
}
actor() { # actor <mode> <the rest of the node as Python dict items>
  printf "{'bypassMode': '%s', 'organizationAdmin': False, 'repositoryRoleName': None, 'deployKey': False, 'actor': None, %s}" "$1" "$2"
}
approval="[{'type': 'PULL_REQUEST', 'parameters': {'__typename': 'PullRequestParameters', 'requiredApprovingReviewCount': 1, 'requireCodeOwnerReview': False}}]"
sam="'actor': {'__typename': 'User', 'login': 'sam-example'}"

ae_fixture "$TMPROOT/claims"
ae_github "repos['example-org/two-words']['rulesets']['nodes'][0]['bypassActors'] = None"
line="$(two_words)"
lacks "a bypass list GitHub returned as nothing is never written as no bypass" "no bypass" "$line"
same "it is written as a list GitHub does not show" \
  "**Trusted repo: example-org/two-words** (private): Second invented app, with a space in its folder. Checkout $AE_HOME/Apps/Two Words. Default branch main, protected by one active ruleset. A ruleset that bypass actors GitHub does not show this account may bypass sets these rules: changes land only through a pull request (0 approvals required) and 1 required status check must pass. That protection does not block force pushes or deletion of main." \
  "$line"
ae_github "repos['example-org/two-words']['rulesets']['nodes'][0]['bypassActors'] = {'nodes': []}"
line="$(two_words)"
lacks "nor is a bypass list with no count" "no bypass" "$line"
has "which is not shown either" "bypass actors GitHub does not show this account" "$line"

# A team whose members GitHub hides may hold the account, so the choice to leave the account's own
# bypass out never takes that team off the line.
ae_fixture "$TMPROOT/hidden-team"
ae_github "repos['example-org/alpha']['rulesets']['nodes'][0]['bypassActors']['nodes'][0]['actor']['members'] = None"
set_inputs 'd["own_approval_bypass"] = "leave out"'
line="$(labeled "$(list)" "Trusted repo: example-org/alpha")"
has "a team whose members GitHub hides stays on the line" "unless it is merged by the alpha-approvers team (GitHub does not show this account its members)" "$line"
ae_github "repos['example-org/alpha']['rulesets']['nodes'][0]['bypassActors']['nodes'][0]['actor']['members'] = {'totalCount': 7, 'nodes': [{'login': 'pat-example'}]}"
line="$(labeled "$(list)" "Trusted repo: example-org/alpha")"
has "and so does a team GitHub listed only part of" "the alpha-approvers team (7 members, not all of them read, so sam-example, the account sessions on this Mac run as, may be one)" "$line"

# A part of the answer GitHub left out is no statement that the repository has no rule.
for part in "['rulesets'] = None" "['rulesets']['nodes'][0]['rules'] = None" "['rulesets']['nodes'][0]['conditions'] = None" \
            "['rulesets'] = {'nodes': []}"; do
  parts=$((${parts:-0} + 1))
  ae_fixture "$TMPROOT/part$parts"
  ae_github "repos['example-org/two-words']$part"
  out="$(gen 2>&1)"; code=$?
  same "an answer missing a part ($part) builds no line and exits 3" 3 "$code"
  has "naming the repository it could not read" "example-org/two-words" "$out"
  lacks "and building no line from it" "+**Trusted repo" "$out"
done
ae_fixture "$TMPROOT/pathless"
ae_github "top['errors'] = [{'type': 'SERVICE_UNAVAILABLE', 'message': 'Something went wrong while executing your query.'}]"
out="$(gen 2>&1)"; code=$?
same "an error GitHub ties to no repository leaves the whole answer unread" 3 "$code"
has "saying what GitHub said" "Something went wrong" "$out"
lacks "and building no line" "+**Trusted repo" "$out"

# A bypass on the only rule that asks for a pull request is a bypass of the pull request, so its
# holder can push straight to the branch. That is never worded as covering the approval only, and
# the choice to leave the account's own approval bypass out does not hide it.
ae_fixture "$TMPROOT/direct"
one_ruleset "$approval" "{'totalCount': 1, 'nodes': [$(actor ALWAYS "$sam")]}"
line="$(two_words)"
same "an always bypass on the only pull request rule says its holder can push to the branch" \
  "**Trusted repo: example-org/two-words** (private): Second invented app, with a space in its folder. Checkout $AE_HOME/Apps/Two Words. Default branch main, protected by one active ruleset. A pull request needs 1 approval, which sam-example, the account sessions on this Mac run as, may bypass. That bypass covers the pull request itself, so whoever holds it can push straight to main. That protection does not block force pushes or deletion of main." \
  "$line"
lacks "and never that it covers the approval only" "covers the approval only" "$line"
set_inputs 'd["own_approval_bypass"] = "leave out"'
line="$(two_words)"
has "told to leave the approval bypass out, a bypass of the push is still said" "sam-example, the account sessions on this Mac run as, may bypass" "$line"
has "with what it allows" "push straight to main" "$line"
one_ruleset "$approval" "{'totalCount': 1, 'nodes': [$(actor PULL_REQUEST "$sam")]}"
same "a bypass that only merges a pull request without the approval is the one that choice leaves out" \
  "**Trusted repo: example-org/two-words** (private): Second invented app, with a space in its folder. Checkout $AE_HOME/Apps/Two Words. Default branch main, protected by one active ruleset. A pull request needs 1 approval. That protection does not block force pushes or deletion of main." \
  "$(two_words)"
set_inputs 'd["own_approval_bypass"] = "say"'
has "and said, it is worded as covering the approval only" "A pull request needs 1 approval unless it is merged by sam-example, the account sessions on this Mac run as. That bypass covers the approval only." "$(two_words)"
pat="'actor': {'__typename': 'User', 'login': 'pat-example'}"
one_ruleset "$approval" "{'totalCount': 2, 'nodes': [$(actor PULL_REQUEST "$sam"), $(actor ALWAYS "$pat")]}"
has "one bypass of each kind: each is worded as what it covers" \
  "A pull request needs 1 approval unless it is merged by sam-example, the account sessions on this Mac run as, a bypass that covers the approval only. The pull request itself may be bypassed by pat-example: whoever holds that bypass can push straight to main." "$(two_words)"

# A role or an organization admin bypass is tied to the account where GitHub says what it holds.
ae_fixture "$TMPROOT/role"
# No other bypass of the account's own on this Mac, so the choice is asked for the role alone.
ae_github "
for one in repos['example-org/alpha']['rulesets']['nodes']:
    one['bypassActors'] = {'totalCount': 0, 'nodes': []}"
one_ruleset "$approval" "{'totalCount': 1, 'nodes': [$(actor ALWAYS "'repositoryRoleName': 'admin'")]}"
ae_github "repos['example-org/two-words']['viewerPermission'] = 'ADMIN'"
has "a role the account holds is said to be held by it" "anyone with the admin role (which sam-example, the account sessions on this Mac run as, holds) may bypass" "$(two_words)"
ae_github "repos['example-org/two-words']['viewerPermission'] = 'WRITE'"
line="$(two_words)"
has "a role above the account's own is named alone" "which anyone with the admin role may bypass" "$line"
lacks "with no word about the account" "sam-example" "$line"
ae_github "repos['example-org/two-words']['viewerPermission'] = None"
has "a role GitHub does not place the account against may be held by it" "anyone with the admin role (which sam-example, the account sessions on this Mac run as, may hold)" "$(two_words)"
one_ruleset "$approval" "{'totalCount': 1, 'nodes': [$(actor ALWAYS "'organizationAdmin': True")]}"
ae_github "repos['example-org/two-words']['owner'] = {'__typename': 'Organization', 'viewerCanAdminister': True}"
has "an organization admin bypass is tied to the account the same way" "an organization admin (which sam-example, the account sessions on this Mac run as, is)" "$(two_words)"
one_ruleset "$approval" "{'totalCount': 1, 'nodes': [$(actor PULL_REQUEST "'repositoryRoleName': 'admin'")]}"
ae_github "repos['example-org/two-words']['viewerPermission'] = 'ADMIN'"
set_inputs 'del d["own_approval_bypass"]'
out="$(gen 2>&1)"; code=$?
same "and a role the account holds asks for the choice like any bypass of its own" 2 "$code"
has "naming the choice" "own_approval_bypass" "$out"

# A branch protection rule: who may skip its pull request is read, never taken from one flag.
classic() { # classic <isAdminEnforced> <pull request allowances> <force push allowances>
  ae_github "
repos['other-org/beta']['defaultBranchRef']['branchProtectionRule'] = {
  'requiresApprovingReviews': True, 'requiredApprovingReviewCount': 1, 'requiresCodeOwnerReviews': False,
  'requiresStatusChecks': False, 'requiredStatusCheckContexts': [], 'allowsForcePushes': False, 'allowsDeletions': False,
  'requiresLinearHistory': False, 'isAdminEnforced': $1, 'bypassPullRequestAllowances': $2, 'bypassForcePushAllowances': $3}"
}
beta() { labeled "$(list)" "Trusted repo: other-org/beta"; }
none="{'totalCount': 0, 'nodes': []}"
ae_fixture "$TMPROOT/classic"
classic True "$none" "$none"
has "a branch protection rule nobody may bypass is said to have no bypass" \
  "Default branch main, protected by a branch protection rule with no bypass: changes land only through a pull request with 1 approval and force pushes and deletion of main are blocked." "$(beta)"
classic True "{'totalCount': 1, 'nodes': [{'actor': {'__typename': 'User', 'login': 'pat-example'}}]}" "$none"
line="$(beta)"
lacks "one that lets somebody skip the pull request is never written as no bypass" "with no bypass: changes land only through a pull request" "$line"
has "it names who may skip it, and that they can push to the branch" \
  "A pull request needs 1 approval, which pat-example may bypass. That bypass covers the pull request itself, so whoever holds it can push straight to main." "$line"
has "and keeps what nobody may bypass apart" "force pushes and deletion of main are blocked, with no bypass" "$line"
classic True None "$none"
has "allowances GitHub does not show are written as not shown" "which bypass actors GitHub does not show this account may bypass" "$(beta)"
classic True "$none" "{'totalCount': 1, 'nodes': [{'actor': {'__typename': 'App', 'slug': 'release-bot'}}]}"
line="$(beta)"
has "an allowance to force push is said of the force push alone" \
  "Part of the branch protection rule, which the release-bot app may bypass, sets these rules: force pushes to main are blocked." "$line"
has "beside what nobody may bypass" "changes land only through a pull request with 1 approval and deletion of main is blocked, with no bypass" "$line"
classic False "$none" "$none"
ae_github "repos['other-org/beta']['viewerPermission'] = 'ADMIN'"
line="$(beta)"
has "with admins not held to it, the admin role may bypass all of it" \
  "Default branch main, protected by a branch protection rule. The branch protection rule, which anyone with the admin role (which sam-example, the account sessions on this Mac run as, holds) may bypass, sets these rules: changes land only through a pull request with 1 approval and force pushes and deletion of main are blocked." "$line"
lacks "and it is not called a ruleset" "A ruleset" "$line"

# Which branches a ruleset covers, read as GitHub reads the pattern. Where two readings of a
# pattern differ, the ruleset is claimed for the branch only when both say it covers it.
ae_fixture "$TMPROOT/patterns"
covered="protected by one active ruleset"
for pattern in 'refs/heads/[m]ain' 'refs/heads/[a-z]ain' 'refs/heads/{main,dev}' 'refs/heads/ma?n' 'refs/**/main'; do
  ae_github "repos['example-org/two-words']['rulesets']['nodes'][0]['conditions']['refName'] = {'include': ['~ALL'], 'exclude': ['$pattern']}"
  lacks "a ruleset whose exclude pattern $pattern takes main out is not claimed for main" "$covered" "$(two_words)"
done
for pattern in 'refs/heads/[!m]ain' 'refs/heads/{dev,next}' 'refs/heads/mai' 'refs/heads/*/main'; do
  ae_github "repos['example-org/two-words']['rulesets']['nodes'][0]['conditions']['refName'] = {'include': ['~ALL'], 'exclude': ['$pattern']}"
  has "a ruleset whose exclude pattern $pattern leaves main in is claimed for it" "$covered" "$(two_words)"
done
ae_github "repos['example-org/two-words']['rulesets']['nodes'][0]['conditions']['refName'] = {'include': ['refs/heads/{main,dev}'], 'exclude': []}"
lacks "an include pattern only one reading of which covers main is not claimed" "$covered" "$(two_words)"
ae_github "repos['example-org/two-words']['rulesets']['nodes'][0]['conditions']['refName'] = {'include': ['refs/heads/[m]ain'], 'exclude': []}"
has "an include pattern with a set that covers main is claimed" "$covered" "$(two_words)"
ae_github "repos['example-org/two-words']['rulesets']['nodes'][0]['conditions']['refName'] = {'include': ['~ALL'], 'exclude': ['refs/heads/[main']}"
out="$(gen 2>&1)"; code=$?
same "a pattern that cannot be read builds no line and exits 3" 3 "$code"
has "naming the pattern" "refs/heads/[main" "$out"

# A code owner review with no count of approvals is asked only of files that have an owner.
ae_fixture "$TMPROOT/owner"
one_ruleset "[{'type': 'PULL_REQUEST', 'parameters': {'__typename': 'PullRequestParameters', 'requiredApprovingReviewCount': 0, 'requireCodeOwnerReview': True}}]" "{'totalCount': 0, 'nodes': []}"
line="$(two_words)"
has "a code owner review with no approval count is worded as that" "a pull request with a code owner's approval on files that have an owner" "$line"
lacks "and never as one approval on every pull request" "1 code owner approval" "$line"

# ---------------------------------------------------------------------------
# The id is of one list: a list that changed after it was shown is not saved under it.
# ---------------------------------------------------------------------------
ae_fixture "$TMPROOT/stale-github"
shown="$(gen 2>&1)"; old="$(ae_id "$shown")"
before="$(sha "$AE_SETTINGS")"
ae_github "repos['example-org/two-words']['rulesets'] = {'totalCount': 0, 'nodes': []}"
out="$(gen --yes "$old" 2>&1)"; code=$?
same "an id shown before GitHub's answers changed is refused" 2 "$code"
has "saying it is not the id of the list as it is now" "is not the id of the list shown above" "$out"
same "and nothing is saved" "$before" "$(sha "$AE_SETTINGS")"
ae_fixture "$TMPROOT/stale-list"
shown="$(gen 2>&1)"; old="$(ae_id "$shown")"
python3 - "$AE_SETTINGS" <<'EOF'
import json, sys
d = json.load(open(sys.argv[1]))
d["autoMode"]["environment"].append("**A line added by hand**: after the diff was shown")
json.dump(d, open(sys.argv[1], "w"), indent=2)
EOF
before="$(sha "$AE_SETTINGS")"
out="$(gen --yes "$old" 2>&1)"; code=$?
same "an id shown before the list itself changed is refused" 2 "$code"
same "and the list as it is now is left alone" "$before" "$(sha "$AE_SETTINGS")"
ls "$AE_STATE"/settings-before-* > /dev/null 2>&1 \
  && check "with no copy kept, since nothing was saved" "a copy was written" \
  || check "with no copy kept, since nothing was saved" ok
# The settings file changing between the read and the save, which no id can see.
ae_fixture "$TMPROOT/raced"
out="$(ae_run python3 -B - "$AE_GEN" "$AE_SETTINGS" <<'EOF' 2>&1
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("automode_environment", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
where = m.Where()
raw, text, data = m.read_settings(where.settings)
with open(sys.argv[2], "ab") as fh:
    fh.write(b"\n")
try:
    m.save(where, raw, text.replace("Example Cloud", "Another Cloud"))
    print("saved")
except m.Refused as exc:
    print("refused: %s" % exc)
EOF
)"
has "a settings file something else changed while this ran is not written over" "refused:" "$out"
has "and it says so" "changed by something else while this ran" "$out"
lacks "the file keeps the other writer's bytes" "Another Cloud" "$(cat "$AE_SETTINGS")"
ls "$AE_STATE"/settings-before-* > /dev/null 2>&1 \
  && check "and the copy made for the save is taken away again" "a copy was left" \
  || check "and the copy made for the save is taken away again" ok

# ---------------------------------------------------------------------------
# Which account GitHub was read as is said before anything is signed off, and a read made as an
# account other than the one this Mac's file names is a read that could not be made.
# ---------------------------------------------------------------------------
ae_fixture "$TMPROOT/account"
out="$(gen 2>&1)"
has "the diff says which account GitHub was read as" "GitHub was read as sam-example" "$out"
set_inputs 'd["account"] = "sam-example"'
out="$(gen 2>&1)"; code=$?
same "read as the account this Mac's file names, the diff is shown" 0 "$code"
set_inputs 'd["account"] = "pat-example"'
out="$(gen 2>&1)"; code=$?
same "read as another account, it exits 3" 3 "$code"
has "saying it could not read as that account" "could not read GitHub: gh is signed in as sam-example" "$out"
lacks "and building no line" "+**Trusted repo" "$out"
kept="$(sha "$AE_STATE/reading.local.json")"
out="$(AE_NOW_IS=$((AE_NOW + 3600)) gen --read 2>&1)"; code=$?
same "the daily read as another account exits 3 too" 3 "$code"
same "and keeps the reading made as the right one" "$kept" "$(sha "$AE_STATE/reading.local.json")"
same "recording a try that failed" "False" "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["ok"])' "$AE_STATE/attempt.local.json" 2>&1)"

# ---------------------------------------------------------------------------
# An account that is an admin of the repository can edit or delete what protects it, so a line
# says so wherever GitHub shows the account holds that role there, and only there.
# ---------------------------------------------------------------------------
ae_fixture "$TMPROOT/admin"
is_admin="sam-example, the account sessions on this Mac run as, is an admin of this repository"
lacks "a role GitHub did not show says nothing about what the account can change" "is an admin of this repository" "$(list)"
ae_github "repos['example-org/two-words']['viewerPermission'] = 'ADMIN'"
L="$(list)"
line="$(labeled "$L" "Trusted repo: example-org/two-words")"
case "$line" in
  *" $is_admin, so it can edit or delete its rulesets.") check "an account GitHub shows as an admin of the repository can edit or delete its rulesets" ok ;;
  *) check "an account GitHub shows as an admin of the repository can edit or delete its rulesets" "the line: ${line:0:1500}" ;;
esac
lacks "said only on the line of the repository it is an admin of" "is an admin of this repository" "$(labeled "$L" "Trusted repo: example-org/alpha")"
ae_github "repos['example-org/two-words']['viewerPermission'] = 'MAINTAIN'"
lacks "a role under admin says nothing" "is an admin of this repository" "$(two_words)"
# A ruleset the organization sets is not the repository's to change.
ae_github "
repos['example-org/two-words']['viewerPermission'] = 'ADMIN'
repos['example-org/two-words']['rulesets']['nodes'][0]['source'] = {'__typename': 'Organization'}"
lacks "an admin of a repository whose only ruleset its organization sets is not said to be able to change it" "can edit or delete" "$(two_words)"
ae_github "repos['example-org/two-words']['owner'] = {'__typename': 'Organization', 'viewerCanAdminister': True}"
has "unless GitHub shows it administers the organization too" "$is_admin and of its organization, so it can edit or delete its rulesets." "$(two_words)"
ae_github "
repos['example-org/alpha']['viewerPermission'] = 'ADMIN'
repos['example-org/alpha']['owner'] = {'__typename': 'Organization', 'viewerCanAdminister': False}
repos['example-org/alpha']['rulesets']['nodes'][1]['source'] = {'__typename': 'Organization'}"
has "with rulesets of both kinds, only the repository's own are said to be its to change" \
  "$is_admin, so it can edit or delete the three rulesets this repository sets itself. GitHub does not show that it can change the one set above the repository." \
  "$(labeled "$(list)" "Trusted repo: example-org/alpha")"
ae_github "del repos['example-org/alpha']['rulesets']['nodes'][1]['source']"
has "a ruleset GitHub names no source for is not said to be the repository's" "GitHub does not show that it can change the one set above the repository." "$(labeled "$(list)" "Trusted repo: example-org/alpha")"
ae_github "repos['other-org/beta']['viewerPermission'] = 'ADMIN'"
has "an admin of a repository with nothing on its branch can change any ruleset added to it" "$is_admin, so it can edit or delete any ruleset added to it." "$(beta)"
classic True "$none" "$none"
has "a branch protection rule is named as what it can change" "$is_admin, so it can edit or delete its branch protection rule." "$(beta)"
ae_github "repos['example-org/old']['viewerPermission'] = 'ADMIN'"
lacks "an archived repository's line says nothing of it" "is an admin of this repository" "$(labeled "$(list)" "Trusted repo: example-org/old")"

# A ruleset left off a line because its pattern has two readings is not a repository with none.
ae_fixture "$TMPROOT/unplaced"
lacks "a ruleset no reading of which covers main is not mentioned" "may or may not cover" "$(labeled "$(list)" "Trusted repo: example-org/alpha")"
ae_github "repos['example-org/two-words']['rulesets']['nodes'][0]['conditions']['refName'] = {'include': ['refs/heads/{main,dev}'], 'exclude': []}"
line="$(two_words)"
lacks "a ruleset whose pattern may cover main is never written as no ruleset" "GitHub has no ruleset" "$line"
has "it is written as one this command cannot place" "GitHub has one ruleset whose branch pattern may or may not cover main, so its rules are not claimed here, and no other ruleset or branch protection is on main." "$line"
ae_github "repos['example-org/alpha']['rulesets']['nodes'][0]['conditions']['refName'] = {'include': ['~ALL'], 'exclude': ['refs/heads/{main,dev}']}"
has "beside rulesets that do cover main, it is a sentence of its own" "One more ruleset has a branch pattern that may or may not cover main, so its rules are not claimed here." "$(labeled "$(list)" "Trusted repo: example-org/alpha")"

# ---------------------------------------------------------------------------
# A read GitHub answers for no repository is a read that failed, and so is one answered as two
# accounts: the last good reading stays, and the days without a read go on being counted.
# ---------------------------------------------------------------------------
ae_fixture "$TMPROOT/empty"
gen --read > /dev/null 2>&1
kept="$(sha "$AE_STATE/reading.local.json")"
ae_github "top['errors'] = [{'message': 'Something went wrong while executing your query.'}]"
out="$(AE_NOW_IS=$((AE_NOW + 3600)) gen --read 2>&1)"; code=$?
same "a daily read GitHub answers for no repository exits 3" 3 "$code"
has "saying what GitHub said" "Something went wrong" "$out"
same "and keeps the last good reading" "$kept" "$(sha "$AE_STATE/reading.local.json")"
same "recorded as a try that failed" "False" "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["ok"])' "$AE_STATE/attempt.local.json" 2>&1)"
[ -s "$AE_STATE/asked-since" ] && check "and counted toward the days without a read" ok \
  || check "and counted toward the days without a read" "no asked-since under $AE_STATE: $(ls "$AE_STATE" | tr '\n' ' ')"
ae_fixture "$TMPROOT/two-accounts"
ae_github "top['viewer'] = ['sam-example', 'pat-example']"
AE_ENV=(AUTOMODE_ENV_BATCH=1)
out="$(gen --read 2>&1)"; code=$?
AE_ENV=()
same "a read GitHub answered as two accounts exits 3" 3 "$code"
has "naming both" "sam-example and pat-example" "$out"
[ ! -e "$AE_STATE/reading.local.json" ] && check "and keeps no reading made that way" ok \
  || check "and keeps no reading made that way" "a reading was kept under $AE_STATE"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
