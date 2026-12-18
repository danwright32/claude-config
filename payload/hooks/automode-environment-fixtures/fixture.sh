#!/usr/bin/env bash
# fixture.sh: one invented Mac for the suites of lib/automode_environment.py, check-trusted-paths.sh
# and project-list-nudge.sh, so the three judge the same settings, project list and GitHub answers.
# Sourced, never run. Every name in it is invented; the shape of each GitHub answer is the shape
# GitHub's GraphQL API gave for real rulesets on 2026-12-17 (a team bypass, a user bypass, a tag
# ruleset, a bypass actor returned as null to an account that may not see it).
#
#   ae_fixture ROOT   builds the Mac under ROOT and sets AE_ROOT, AE_HOME, AE_CLAUDE, AE_SETTINGS,
#                     AE_PROJECTS, AE_INPUTS, AE_STATE, AE_GH_DIR, AE_GEN and AE_NOW.
#   ae_run CMD...     runs CMD as that Mac: its HOME, its clock (AE_NOW_IS in place of AE_NOW when
#                     set), its stand ins for gh and claude, and each NAME=value in the array AE_ENV.
#   ae_github EXPR    changes what the stand in GitHub answers: EXPR is Python run with `repos`
#                     (owner/name -> the repository node) and `top` (the whole file) in scope.
#                     top["errors"] is a list of errors the answer then carries as they are, and
#                     top["viewer"] the account it answers as: a list answers the first call as
#                     its first, the next as its second, and every later call as its last.
#   ae_calls          how many times gh has been run since the fixture was built.
#   ae_id TEXT        the id of the list the command showed in TEXT, or nothing when it showed none.
#
# The stand in gh answers a GraphQL query from $AE_GH_DIR/repos.json by the aliases the query names,
# fails as a dropped connection does while $AE_GH_DIR/down exists, and logs under GH_DEBUG=api the
# allowance GHA_FAKE_ALLOWANCE names, as gh does (gh-allowance-fixtures/fake-log.sh).

ae_fixture() { # <root>
  local here
  here="${BASH_SOURCE[0]%/*}"; [ "$here" != "${BASH_SOURCE[0]}" ] || here=.
  here="$(cd "${here:-/}" && pwd)"
  # A path as the shell prints it: a temporary folder's name can carry a doubled slash, and a line
  # is written with the path the command normalized.
  mkdir -p "$1"
  AE_ROOT="$(cd "$1" && pwd)"
  AE_HOME="$AE_ROOT/home"
  AE_CLAUDE="$AE_HOME/.claude"
  AE_SETTINGS="$AE_CLAUDE/settings.json"
  AE_PROJECTS="$AE_CLAUDE/projects.local.txt"
  AE_INPUTS="$AE_CLAUDE/automode-environment.local.json"
  AE_STATE="$AE_CLAUDE/state/automode-environment"
  AE_GH_DIR="$AE_ROOT/github"
  AE_GEN="$here/../lib/automode_environment.py"
  # 2026-12-17 15:00:00 UTC.
  AE_NOW=1797519600
  mkdir -p "$AE_CLAUDE" "$AE_GH_DIR" "$AE_ROOT/allowance" "$AE_HOME/Apps/NoOrigin"

  ae_checkout "Apps/Alpha" "https://github.com/example-org/alpha.git"
  ae_checkout "Apps/Two Words" "git@github.com:example-org/two-words.git"
  ae_checkout "Apps/Beta" "https://github.com/other-org/beta"
  ae_checkout "Apps/Old" "https://github.com/example-org/old.git"
  ae_checkout "Apps/Extra" "https://github.com/example-org/extra.git"

  cat > "$AE_PROJECTS" <<EOF
Mac: Test-Mac
This Mac's projects, invented for the suite.

- \`~/Apps/Alpha\`: An invented app. It moved here once.
- \`~/Apps/Two Words\`: Second invented app, with a space in its folder. More history.
- \`$AE_HOME/Apps/Beta\`: the public one
- \`~/Apps/Old\`: retired
- \`~/Apps/NoOrigin\`: a folder that is no checkout
EOF

  # Odd spacing, a float and an escaped letter on purpose: a save that wrote the whole file again
  # would change each of them, and the suite compares the bytes.
  cat > "$AE_SETTINGS" <<EOF
{
  "permissions": {
    "allow": ["Bash(ls:*)"],
    "deny": []
  },
  "env": {"EXAMPLE_FLAG": "kept as it is"},
  "cleanupPeriodDays": 30.0,
  "note": "caf\\u00e9 stays escaped",
  "autoMode": {
    "allow": ["\$defaults", "Read only git commands"],
    "soft_deny": ["\$defaults"],
    "environment": [
      "## Environment",
      "**Organization**: built in line one",
      "**Cloud provider(s)**: Example Cloud",
      "**Repository visibility**: all private",
      "**Default / protected branches**: main everywhere, 0 approvals",
      "**Source control**: example-org/alpha only",
      "**Trusted repos**: $AE_HOME/Apps/Alpha (https://github.com/example-org/alpha.git)",
      "**Org-specific CLIs**: None configured"
    ]
  },
    "odd":   [1,2,   3]
}
EOF

  cat > "$AE_INPUTS" <<'EOF'
{
  "also_repositories": ["~/Apps/Extra"],
  "own_approval_bypass": "say",
  "about": {"~/Apps/Alpha": "Alpha, an invented app"},
  "lines": {"Cloud provider(s)": "**Cloud provider(s)**: Example Cloud, by hand"},
  "drop": ["## Environment"]
}
EOF

  cat > "$AE_GH_DIR/repos.json" <<'EOF'
{
  "viewer": "sam-example",
  "repositories": {
    "example-org/alpha": {
      "nameWithOwner": "example-org/alpha", "visibility": "PRIVATE", "isArchived": false,
      "defaultBranchRef": {"name": "main", "branchProtectionRule": null},
      "rulesets": {"totalCount": 5, "nodes": [
        {"source": {"__typename": "Repository"}, "enforcement": "ACTIVE", "target": "BRANCH",
         "conditions": {"refName": {"include": ["~DEFAULT_BRANCH"], "exclude": []}},
         "bypassActors": {"totalCount": 1, "nodes": [
           {"bypassMode": "PULL_REQUEST", "organizationAdmin": false, "repositoryRoleName": null, "deployKey": false,
            "actor": {"__typename": "Team", "slug": "alpha-approvers", "members": {"totalCount": 1, "nodes": [{"login": "sam-example"}]}}}]},
         "rules": {"totalCount": 1, "nodes": [
           {"type": "PULL_REQUEST", "parameters": {"__typename": "PullRequestParameters", "requiredApprovingReviewCount": 1, "requireCodeOwnerReview": true}}]}},
        {"source": {"__typename": "Repository"}, "enforcement": "ACTIVE", "target": "BRANCH",
         "conditions": {"refName": {"include": ["~DEFAULT_BRANCH"], "exclude": []}},
         "bypassActors": {"totalCount": 0, "nodes": []},
         "rules": {"totalCount": 4, "nodes": [
           {"type": "DELETION", "parameters": null},
           {"type": "NON_FAST_FORWARD", "parameters": null},
           {"type": "PULL_REQUEST", "parameters": {"__typename": "PullRequestParameters", "requiredApprovingReviewCount": 0, "requireCodeOwnerReview": false}},
           {"type": "REQUIRED_STATUS_CHECKS", "parameters": {"__typename": "RequiredStatusChecksParameters", "requiredStatusChecks": [{"context": "one"}, {"context": "two"}, {"context": "three"}]}}]}},
        {"source": {"__typename": "Repository"}, "enforcement": "ACTIVE", "target": "TAG",
         "conditions": {"refName": {"include": ["refs/tags/v*"], "exclude": []}},
         "bypassActors": {"totalCount": 1, "nodes": [
           {"bypassMode": "ALWAYS", "organizationAdmin": false, "repositoryRoleName": null, "deployKey": false,
            "actor": {"__typename": "Team", "slug": "alpha-approvers", "members": {"totalCount": 1, "nodes": [{"login": "sam-example"}]}}}]},
         "rules": {"totalCount": 4, "nodes": [
           {"type": "CREATION", "parameters": null},
           {"type": "UPDATE", "parameters": {"__typename": "UpdateParameters"}},
           {"type": "DELETION", "parameters": null},
           {"type": "NON_FAST_FORWARD", "parameters": null}]}},
        {"source": {"__typename": "Repository"}, "enforcement": "EVALUATE", "target": "BRANCH",
         "conditions": {"refName": {"include": ["~ALL"], "exclude": []}},
         "bypassActors": {"totalCount": 0, "nodes": []},
         "rules": {"totalCount": 1, "nodes": [{"type": "REQUIRED_SIGNATURES", "parameters": null}]}},
        {"source": {"__typename": "Repository"}, "enforcement": "ACTIVE", "target": "BRANCH",
         "conditions": {"refName": {"include": ["refs/heads/release/*"], "exclude": []}},
         "bypassActors": {"totalCount": 0, "nodes": []},
         "rules": {"totalCount": 1, "nodes": [{"type": "LOCK_BRANCH", "parameters": null}]}}
      ]}
    },
    "example-org/two-words": {
      "nameWithOwner": "example-org/two-words", "visibility": "PRIVATE", "isArchived": false,
      "defaultBranchRef": {"name": "main", "branchProtectionRule": null},
      "rulesets": {"totalCount": 1, "nodes": [
        {"source": {"__typename": "Repository"}, "enforcement": "ACTIVE", "target": "BRANCH",
         "conditions": {"refName": {"include": ["refs/heads/main"], "exclude": []}},
         "bypassActors": {"totalCount": 0, "nodes": []},
         "rules": {"totalCount": 2, "nodes": [
           {"type": "PULL_REQUEST", "parameters": {"__typename": "PullRequestParameters", "requiredApprovingReviewCount": 0, "requireCodeOwnerReview": false}},
           {"type": "REQUIRED_STATUS_CHECKS", "parameters": {"__typename": "RequiredStatusChecksParameters", "requiredStatusChecks": [{"context": "one"}]}}]}}
      ]}
    },
    "other-org/beta": {
      "nameWithOwner": "other-org/beta", "visibility": "PUBLIC", "isArchived": false,
      "defaultBranchRef": {"name": "main", "branchProtectionRule": null},
      "rulesets": {"totalCount": 0, "nodes": []}
    },
    "example-org/old": {
      "nameWithOwner": "example-org/old", "visibility": "PRIVATE", "isArchived": true,
      "defaultBranchRef": {"name": "main", "branchProtectionRule": null},
      "rulesets": {"totalCount": 0, "nodes": []}
    },
    "example-org/extra": {
      "nameWithOwner": "example-org/extra", "visibility": "PRIVATE", "isArchived": false,
      "defaultBranchRef": {"name": "main", "branchProtectionRule": null},
      "rulesets": {"totalCount": 1, "nodes": [
        {"source": {"__typename": "Repository"}, "enforcement": "ACTIVE", "target": "BRANCH",
         "conditions": {"refName": {"include": ["refs/heads/main"], "exclude": []}},
         "bypassActors": {"totalCount": 1, "nodes": [null]},
         "rules": {"totalCount": 3, "nodes": [
           {"type": "DELETION", "parameters": null},
           {"type": "NON_FAST_FORWARD", "parameters": null},
           {"type": "REQUIRED_STATUS_CHECKS", "parameters": {"__typename": "RequiredStatusChecksParameters", "requiredStatusChecks": [{"context": "one"}]}}]}}
      ]}
    }
  }
}
EOF

  cat > "$AE_ROOT/fake-gh.py" <<'EOF'
import json, os, re, sys
d = os.environ["FAKE_GH_DIR"]
with open(os.path.join(d, "calls.log"), "a") as log:
    log.write(" ".join(sys.argv[1:3]) + "\n")
if os.path.exists(os.path.join(d, "down")):
    sys.stderr.write("error connecting to api.github.com\n")
    sys.exit(1)
query = next((a[len("query="):] for a in sys.argv if a.startswith("query=")), "")
with open(os.path.join(d, "repos.json")) as fh:
    top = json.load(fh)
who = top["viewer"]
if isinstance(who, list):
    with open(os.path.join(d, "calls.log")) as log:
        who = who[min(len(log.readlines()), len(who)) - 1]
data, errors = {"viewer": {"login": who}}, []
STRING = r'("(?:[^"\\]|\\.)*")'
for alias, owner, name in re.findall(r"(\w+): repository\(owner: %s, name: %s\)" % (STRING, STRING), query):
    slug = json.loads(owner) + "/" + json.loads(name)
    data[alias] = top["repositories"].get(slug)
    if data[alias] is None:
        errors.append({"type": "NOT_FOUND", "path": [alias],
                       "message": "Could not resolve to a Repository with the name '%s'." % slug})
errors.extend(top.get("errors") or [])
out = {"data": data}
if errors:
    out["errors"] = errors
print(json.dumps(out))
if errors:
    sys.stderr.write("gh: %s\n" % errors[0]["message"])
    sys.exit(1)
EOF
  printf '#!/bin/bash\n. %q && gha_fake_log\nexec python3 -I %q "$@"\n' \
    "$here/../gh-allowance-fixtures/fake-log.sh" "$AE_ROOT/fake-gh.py" > "$AE_ROOT/gh-run"
  # `claude auto-mode defaults`, as far as the generator reads it: the built in environment lines.
  cat > "$AE_ROOT/claude-run" <<'EOF'
#!/bin/bash
[ "$1 $2" = "auto-mode defaults" ] || { echo "unexpected: $*" >&2; exit 64; }
printf '%s\n' '{"allow": [], "soft_deny": [], "hard_deny": [], "environment": ["**Organization**: built in line one", "**Trusted repo**: the repository the session started in"]}'
EOF
  chmod +x "$AE_ROOT/gh-run" "$AE_ROOT/claude-run"
}

ae_checkout() { # <folder under the home> <origin address>
  mkdir -p "$AE_HOME/$1"
  git -C "$AE_HOME/$1" init -q
  git -C "$AE_HOME/$1" remote add origin "$2"
}

ae_run() {
  env -u GHA_RUN -u GHA_FAKE_ALLOWANCE -u GH_ALLOWANCE_FLOOR \
    HOME="$AE_HOME" CLAUDE_HOME="$AE_CLAUDE" TZ=UTC AUTOMODE_ENV_NOW="${AE_NOW_IS:-$AE_NOW}" \
    AUTOMODE_ENV_GH="$AE_ROOT/gh-run" AUTOMODE_ENV_CLAUDE="$AE_ROOT/claude-run" \
    FAKE_GH_DIR="$AE_GH_DIR" GH_ALLOWANCE_STATE_DIR="$AE_ROOT/allowance" ${AE_ENV[@]+"${AE_ENV[@]}"} "$@"
}

ae_github() { # <python statements>
  python3 - "$AE_GH_DIR/repos.json" "$1" <<'EOF'
import json, sys
with open(sys.argv[1], encoding="utf-8", errors="strict") as fh:
    top = json.load(fh)
repos = top["repositories"]
exec(sys.argv[2])
with open(sys.argv[1], "w", encoding="utf-8", errors="strict") as fh:
    json.dump(top, fh)
EOF
}

ae_calls() {
  if [ -f "$AE_GH_DIR/calls.log" ]; then grep -c . "$AE_GH_DIR/calls.log"; else echo 0; fi
}

ae_id() { # <what the command printed>
  local re='--yes ([0-9a-f]{12})'
  if [[ "$1" =~ $re ]]; then printf '%s\n' "${BASH_REMATCH[1]}"; fi
}
