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
id_of() { printf '%s\n' "$1" | sed -n 's/.*--yes \([0-9a-f]\{12\}\).*/\1/p' | head -1; }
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
[ -n "$(id_of "$out")" ] && check "and gives the id a save needs" ok || check "and gives the id a save needs" "no --yes id in: ${out:0:1500}"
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
out="$(gen --yes "$(id_of "$shown")" 2>&1)"; code=$?
same "a save with the shown diff's id exits 0" 0 "$code"
has "and says it saved" "Saved" "$out"
copy="$(ls "$AE_STATE"/settings-before-*.local.json 2>/dev/null | head -1)"
[ -n "$copy" ] && cmp -s "$copy" "$TMPROOT/save/original.json" \
  && check "a copy of the file as it was is kept first" ok \
  || check "a copy of the file as it was is kept first" "no copy equal to the original under $AE_STATE"
has "the save says where the copy is" "$copy" "$out"
outside="$(python3 - "$TMPROOT/save/original.json" "$AE_SETTINGS" <<'EOF'
import json, sys
old, new = open(sys.argv[1]).read(), open(sys.argv[2]).read()
a, b = old.index('"environment": ['), new.index('"environment": [')
za, zb = old.index("]", old.index("Org-specific")), new.index("]", new.index("Org-specific"))
print("same" if old[:a] == new[:b] and old[za:] == new[zb:] else "differs")
print("list" if json.loads(new)["autoMode"]["environment"][0] == "$defaults" else "nolist")
EOF
)"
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
printf '{"own_aproval_bypass": "say"}\n' > "$AE_INPUTS"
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
out="$(gen --yes "$(id_of "$shown")" 2>&1)"; code=$?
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

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
