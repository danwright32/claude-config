#!/bin/bash
# Tests for sleep mode's per repository merge and deploy lists (claude-config#843), which are each
# Mac's own ~/.claude/mods/sleep-repos.local.json since claude-config#1568: they name work
# repositories, and this repository is public, so the lists Dan confirmed on 2026-10-07 live only
# on his Macs. The mod reads the file with readRepoLists (mods/scope-modes/hooks/mergedeploy.ts),
# which closes every repository for the night when it does not read, so a file that does not parse
# would silently stop every overnight merge.
#
# What is held here:
#   1. The shape the reader requires, and the precedence it applies (an owner that waits first, in
#      any case, then mayDeploy, then mergeOnly, else asked), on an invented fixture shaped like
#      Dan's decision: two repositories held with mergeDeploys true, every repository of one owner
#      waiting whether or not a list names it, and the rest allowed to deploy. The mod's own tests
#      prove the reader; this holds the same rules on CI, where the mod tests cannot run.
#   2. The checks can fail: a copy on both lists, one that does not parse, one listing a repository
#      under an owner that waits, and one without the owner rule.
#   3. This Mac's own file, when it has one, reads as the mod reads it. A Mac without one is said,
#      not failed: the mod then closes every repository for the night and says why itself.
# No work organisation or repository name belongs in this file.
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
pass=0; fail=0
check(){   # $1 = name  $2 = "ok" or the evidence of failure
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}
# A fault the validator must name. Its answer is never handed to check as it is: "ok" from a
# validator that missed the fault would count as a pass.
caught(){   # $1 = name  $2 = the words that name the fault  $3 = what the validator answered
  case "$3" in *"$2"*) check "$1" ok ;; *) check "$1" "not caught, it answered: $3" ;; esac
}

if ! command -v python3 >/dev/null 2>&1; then
  echo "FAIL: python3 is not installed, so the lists could not be read"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/sleep-repos.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

shape_of(){
  python3 - "$1" <<'PY' 2>&1
import json, re, sys
slug = re.compile(r"^[\w.-]+/[\w.-]+$")
workflow = re.compile(r"^[\w.-]+\.ya?ml\Z", re.ASCII)
owner = re.compile(r"^[\w.-]+$")
try:
    j = json.load(open(sys.argv[1]))
except Exception as e:
    print("does not parse: %s" % e); sys.exit(0)
if not isinstance(j, dict): print("not a record"); sys.exit(0)
v = j.get("v")
if not isinstance(v, (int, float)) or isinstance(v, bool) or v < 1: print("no version"); sys.exit(0)
if not isinstance(j.get("mergeOnly"), list) or not isinstance(j.get("mayDeploy"), list): print("both lists are not there"); sys.exit(0)
for e in j["mayDeploy"]:
    if not isinstance(e, str) or not slug.match(e): print("bad mayDeploy entry %r" % (e,)); sys.exit(0)
for e in j["mergeOnly"]:
    if not isinstance(e, dict) or not isinstance(e.get("repo"), str) or not slug.match(e["repo"]): print("bad mergeOnly entry %r" % (e,)); sys.exit(0)
    if "mergeDeploys" in e and not isinstance(e["mergeDeploys"], bool): print("bad mergeDeploys on %s" % e["repo"]); sys.exit(0)
    if "adminMerge" in e and e["adminMerge"] != "green-pinned": print("bad adminMerge on %s" % e["repo"]); sys.exit(0)
    if "deployingMerge" in e and e["deployingMerge"] != "green-pinned": print("bad deployingMerge on %s" % e["repo"]); sys.exit(0)
    if "deployingMerge" in e and e.get("mergeDeploys") is not True: print("deployingMerge without mergeDeploys true on %s" % e["repo"]); sys.exit(0)
    if "deployingMerge" in e and "deployChecks" not in e: print("deployingMerge without deployChecks on %s" % e["repo"]); sys.exit(0)
    if "deployChecks" in e and "deployingMerge" not in e: print("deployChecks without deployingMerge on %s" % e["repo"]); sys.exit(0)
    if "deployChecks" in e:
        c = e["deployChecks"]
        if not isinstance(c, list) or not c or not all(isinstance(n, str) and n.strip() for n in c): print("bad deployChecks on %s" % e["repo"]); sys.exit(0)
    if "nightWorkflows" in e:
        f = e["nightWorkflows"]
        if not isinstance(f, list) or not f or not all(isinstance(n, str) and workflow.match(n) for n in f): print("bad nightWorkflows on %s" % e["repo"]); sys.exit(0)
w = j.get("waitOwners", [])
if not isinstance(w, list): print("waitOwners is not a list"); sys.exit(0)
for e in w:
    if not isinstance(e, str) or not owner.match(e): print("bad waitOwners entry %r" % (e,)); sys.exit(0)
both = {e["repo"].lower() for e in j["mergeOnly"]} & {r.lower() for r in j["mayDeploy"]}
if both: print("on both lists: %s" % ", ".join(sorted(both))); sys.exit(0)
waiting = {o.lower() for o in w}
under = sorted(r for r in [e["repo"] for e in j["mergeOnly"]] + j["mayDeploy"] if r.split("/")[0].lower() in waiting)
if under: print("listed under an owner that waits: %s" % ", ".join(under)); sys.exit(0)
print("ok")
PY
}

# What each repository does overnight, read with the mod's precedence.
effect_of(){   # $1 = a lists file -> "ok" or each repository that does the wrong thing
  python3 - "$1" <<'PY' 2>&1
import json, sys
j = json.load(open(sys.argv[1]))
waiting = {o.lower() for o in j.get("waitOwners", [])}
def night(repo):
    if repo.split("/")[0].lower() in waiting: return "wait"
    if repo.lower() in {r.lower() for r in j["mayDeploy"]}: return "deploy"
    for e in j["mergeOnly"]:
        if e["repo"].lower() != repo.lower(): continue
        if e.get("mergeDeploys") is False: return "merge"
        return "pinned merge" if e.get("mergeDeploys") is True and e.get("deployingMerge") == "green-pinned" else "wait"
    return "asked"
want = {
    "Studio-Partner/website": "wait",
    # a repository made under that owner after today, which no list names
    "Studio-Partner/a-repo-made-next-year": "wait",
    # the owner in another case
    "STUDIO-PARTNER/website": "wait",
    "studio-partner/Another": "wait",
    "Acme-Corp/bidboard": "wait",
    "acme-corp/Storefront": "wait",
    # a merge there deploys, and its entry lets one run overnight in a pinned form (#4920)
    "Acme-Corp/Pinned-App": "pinned merge",
    "danwright32/claude-config": "deploy",
    "nursedexapp/nursedex": "deploy",
    "Acme-Corp/listener-app": "asked",
}
wrong = ["%s is %s, not %s" % (r, night(r), w) for r, w in want.items() if night(r) != w]
print("ok" if not wrong else "; ".join(wrong))
PY
}

# ---------------------------------------------------------------- 1. the rules, on a fixture
FIX="$WORK/fixture.json"
cat > "$FIX" <<'JSON'
{
  "v": 1,
  "waitOwners": ["Studio-Partner"],
  "mergeOnly": [
    { "repo": "Acme-Corp/bidboard", "mergeDeploys": true },
    { "repo": "Acme-Corp/storefront", "mergeDeploys": true },
    { "repo": "Acme-Corp/pinned-app", "mergeDeploys": true, "deployingMerge": "green-pinned", "deployChecks": ["Deploy app"] }
  ],
  "mayDeploy": ["danwright32/claude-config", "Acme-Corp/enrollment-board", "nursedexapp/nursedex"]
}
JSON
check "a file shaped like Dan's decision reads as the mod reads it" "$(shape_of "$FIX")"
check "every repository of an owner that waits waits, in any case, listed or not; others keep their list" "$(effect_of "$FIX")"

# ---------------------------------------------------------------- 2. the checks can fail
BAD="$WORK/bad.json"
printf '{"v":1,"mergeOnly":[{"repo":"o/x"}],"mayDeploy":["O/X"]}\n' > "$BAD"
out="$(shape_of "$BAD")"
caught "a repository on both lists is caught" "on both lists: o/x" "$out"
printf '{"v":1,"mergeOnly":[{"repo":"o/x","mergeDeploys":false,"adminMerge":"always"}],"mayDeploy":[]}\n' > "$BAD"
out="$(shape_of "$BAD")"
caught "an adminMerge other than green-pinned is caught (#2125)" "bad adminMerge on o/x" "$out"
printf '{"v":1,"mergeOnly":[{"repo":"o/x","mergeDeploys":false,"adminMerge":"green-pinned"}],"mayDeploy":[]}\n' > "$BAD"
check "an adminMerge of green-pinned on a mergeOnly entry reads (#2125)" "$(shape_of "$BAD")"
printf '{"v":1,"mergeOnly":[{"repo":"o/x","mergeDeploys":true,"deployingMerge":"always"}],"mayDeploy":[]}\n' > "$BAD"
out="$(shape_of "$BAD")"
caught "a deployingMerge other than green-pinned is caught (#4920)" "bad deployingMerge on o/x" "$out"
printf '{"v":1,"mergeOnly":[{"repo":"o/x","mergeDeploys":false,"deployingMerge":"green-pinned"}],"mayDeploy":[]}\n' > "$BAD"
out="$(shape_of "$BAD")"
caught "a deployingMerge where a merge does not deploy is caught (#4920)" "deployingMerge without mergeDeploys true on o/x" "$out"
printf '{"v":1,"mergeOnly":[{"repo":"o/x","mergeDeploys":true,"deployingMerge":"green-pinned","deployChecks":["Deploy app"]}],"mayDeploy":[]}\n' > "$BAD"
check "a deployingMerge of green-pinned beside mergeDeploys true and its deploy checks reads (#4920)" "$(shape_of "$BAD")"
printf '{"v":1,"mergeOnly":[{"repo":"o/x","mergeDeploys":true,"deployingMerge":"green-pinned"}],"mayDeploy":[]}\n' > "$BAD"
out="$(shape_of "$BAD")"
caught "a deployingMerge that lists no deploy checks is caught (#4920)" "deployingMerge without deployChecks on o/x" "$out"
for checks in '[]' '[""]' '["Deploy app"," "]' '"Deploy app"' '["Deploy app",7]' 'null'; do
  printf '{"v":1,"mergeOnly":[{"repo":"o/x","mergeDeploys":true,"deployingMerge":"green-pinned","deployChecks":%s}],"mayDeploy":[]}\n' "$checks" > "$BAD"
  out="$(shape_of "$BAD")"
  caught "deployChecks that is not a list of check names is caught: $checks (#4920)" "bad deployChecks on o/x" "$out"
done
printf '{"v":1,"mergeOnly":[{"repo":"o/x","mergeDeploys":true,"deployChecks":["Deploy app"]}],"mayDeploy":[]}\n' > "$BAD"
out="$(shape_of "$BAD")"
caught "deployChecks on an entry that does not say deployingMerge is caught (#4920)" "deployChecks without deployingMerge on o/x" "$out"
printf '{"v":1,"mergeOnly":[{"repo":"o/x","mergeDeploys":false,"nightWorkflows":["visual-baselines.yml","e2e.yaml"]}],"mayDeploy":[]}\n' > "$BAD"
check "nightWorkflows that lists workflow file names reads (#4925)" "$(shape_of "$BAD")"
for files in '[]' '"visual.yml"' '["visual.yml",7]' '[".github/workflows/visual.yml"]' '["visual"]' '["visual.yml "]' '["$FILE.yml"]' 'true' 'null'; do
  printf '{"v":1,"mergeOnly":[{"repo":"o/x","mergeDeploys":false,"nightWorkflows":%s}],"mayDeploy":[]}\n' "$files" > "$BAD"
  out="$(shape_of "$BAD")"
  caught "nightWorkflows that is not a list of workflow file names is caught: $files (#4925)" "bad nightWorkflows on o/x" "$out"
done
printf '{"v":1,' > "$BAD"
out="$(shape_of "$BAD")"
caught "a file that does not parse is caught" "does not parse" "$out"
python3 - "$FIX" "$BAD" <<'PY'
import json, sys
j = json.load(open(sys.argv[1])); j["mayDeploy"].append("studio-partner/website")
json.dump(j, open(sys.argv[2], "w"))
PY
out="$(shape_of "$BAD")"
caught "a mayDeploy entry under an owner that waits is caught" "listed under an owner that waits: studio-partner/website" "$out"
python3 - "$FIX" "$BAD" <<'PY'
import json, sys
j = json.load(open(sys.argv[1])); j.pop("waitOwners", None)
json.dump(j, open(sys.argv[2], "w"))
PY
out="$(effect_of "$BAD")"
caught "a file without the owner rule is caught" "a-repo-made-next-year is asked, not wait" "$out"

# ---------------------------------------------------------------- 3. this Mac's own file
MINE="${SLEEP_REPOS_FILE:-$HOME/.claude/mods/sleep-repos.local.json}"
if [ -f "$MINE" ]; then
  check "this Mac's own lists ($MINE) read as the mod reads them" "$(shape_of "$MINE")"
else
  echo "note: this machine has no $MINE, so its own lists were not checked here (CI has none). Sleep mode closes every repository for the night without it, and says so."
fi

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
