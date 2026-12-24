#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="$DIR/lib/pr-opening-check.sh"
W="$(cd "$(mktemp -d)" && pwd -P)"
case "${W%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$W'" >&2; exit 2 ;; esac
trap 'rm -rf "$W"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  must not contain: $2"; echo "  actual: ${3:0:1500}"; fi; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '${3:0:300}')"; fi; }

command -v jq > /dev/null 2>&1 || {
  echo "SUITE-NOT-RUN jq is not installed, so the count's reading of GitHub's answers cannot be exercised"
  printf 'SUITE-RESULT passed=0 failed=0\n'
  exit 0
}

export HOOK_TESTS_RUNNING=1
export AI_REVIEW_STATE_DIR="$W/state"
export GIT_AUTHOR_DATE='@1767225600 +0000' GIT_COMMITTER_DATE='@1767225600 +0000'
export GH_POLL_STATE_DIR="$W/ghpoll" GH_ALLOWANCE_STATE_DIR="$W/gha" GHA_RUN="tcount" CLAUDE_CODE_SESSION_ID=t5694
export PR_OPENING_CHECK_NOW=1798000000
TIP="0123456789abcdef0123456789abcdef01234567"

mkdir -p "$W/ghbin"
cat > "$W/ghbin/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_DIR/calls"
case "$1 ${2:-}" in
  "auth status") cat "$GH_DIR/auth-status" 2>/dev/null; exit 0 ;;
  "auth token") printf 'token-of-%s\n' "$4"; exit 0 ;;
esac
[ "$1" = api ] || { echo "gh stand in: no answer for: $*" >&2; exit 9; }
shift
raw=""
while [ $# -gt 1 ]; do case "$1" in -H) raw=1; shift 2 ;; *) break ;; esac; done
path="${1#repos/}"; ref=""
case "$path" in *"?ref="*) ref="${path##*\?ref=}"; path="${path%%\?ref=*}" ;; esac
slug="$(printf '%s' "$path" | cut -d/ -f1-2)"; rest="${path#"$slug"}"; rest="${rest#/}"
at="$GH_DIR/repos/$slug"
gone(){ echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
[ -d "$at" ] || gone
if [ -f "$at/account" ] && [ "${GH_TOKEN:-}" != "token-of-$(cat "$at/account")" ]; then gone; fi
if [ -f "$at/fails" ]; then cat "$at/fails" >&2; exit 1; fi
case "$rest" in
  "") printf '{"full_name":"%s","default_branch":"%s"}\n' "$slug" "$(cat "$at/default" 2>/dev/null || echo main)"; exit 0 ;;
  git/ref/heads/*) printf '{"ref":"refs/heads/%s","object":{"sha":"%s"}}\n' "${rest#git/ref/heads/}" "$(cat "$at/tip")"; exit 0 ;;
  contents/.github/workflows)
    [ "$ref" = "$(cat "$at/tip")" ] || { echo "gh stand in: the list was asked at $ref, not at the tip read" >&2; exit 9; }
    [ -d "$at/wf" ] || gone
    if [ -f "$at/list-is" ]; then cat "$at/list-is"; exit 0; fi
    ls "$at/wf" | jq -R -s -c 'split("\n") | map(select(length > 0) | {name: ., type: "file"})'; exit 0 ;;
  contents/.github/workflows/*)
    [ -n "$raw" ] && [ -f "$at/wf/${rest##*/}" ] || gone
    cat "$at/wf/${rest##*/}"; exit 0 ;;
  contents/*)
    [ -f "$at/files/${rest#contents/}" ] || gone
    if [ -n "$raw" ]; then cat "$at/files/${rest#contents/}"; else printf '{"type":"file"}\n'; fi; exit 0 ;;
esac
echo "gh stand in: no answer for: $*" >&2; exit 9
EOS
chmod +x "$W/ghbin/gh"

ready_wf(){ printf 'name: CI\non:\n  pull_request:\n  workflow_dispatch:\n    inputs:\n      ahead:\n        type: boolean\n        default: false\njobs: {}\n'; }
plain_wf(){ printf 'name: CI\non:\n  pull_request:\n  workflow_dispatch:\njobs: {}\n'; }
bare_wf(){ printf 'on:\n  pull_request:\njobs: {}\n'; }
push_wf(){ printf 'on:\n  push:\njobs: {}\n'; }
world(){
  GH_DIR="$W/$1"; export GH_DIR; mkdir -p "$GH_DIR/repos/dwright-pennie/repo-digest/files"; : > "$GH_DIR/calls"
  printf '%s\n' "$TIP" > "$GH_DIR/repos/dwright-pennie/repo-digest/tip"
  LIST="$W/$1-list"; rm -rf "$LIST"; mkdir -p "$LIST/lib"
  git init -q "$LIST"; : > "$LIST/lib/pr-opening-hold.tsv"
  git -C "$LIST" add -A; git -C "$LIST" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m list
  export PR_OPENING_CHECK_HOLD_LIST="$LIST/lib/pr-opening-hold.tsv"
}
repo(){
  local at="$GH_DIR/repos/$1"; shift
  mkdir -p "$at"; printf '%s\n' "$TIP" > "$at/tip"
  while [ $# -gt 0 ]; do mkdir -p "$at/wf"; "$2" > "$at/wf/$1"; shift 2; done
}
lists(){
  printf '{"repos":[%s]}\n' "$1" > "$GH_DIR/repos/dwright-pennie/repo-digest/files/repos.json"
  printf '{"repos":[%s]}\n' "$2" > "$GH_DIR/repos/dwright-pennie/repo-digest/files/repos-weekly.json"
}
count(){ OUT="$(PATH="$W/ghbin:$PATH" bash "$CHECK" count "$@" 2>&1)"; RC=$?; }

echo "C1 the count names, for each repository the digest lists, each pull request workflow and whether the opening check can run it ahead (#5694)"
world c1
repo acme/ready ci.yml ready_wf deploy.yml push_wf
repo acme/mixed ci.yml ready_wf labels.yml bare_wf build.yml plain_wf
repo acme/none
lists '{"owner":"acme","name":"ready","label":"R"},{"owner":"acme","name":"mixed"}' '{"owner":"acme","name":"none"},{"owner":"acme","name":"ready"}'
count
check_eq "C1 a count with a workflow not ready exits 1" "1" "$RC"
check "C1 the repository whose workflows are all ready says so" "acme/ready (main at 0123456): 1 pull request workflow, 0 not ready." "$OUT"
check "C1 naming the ready one" "  ready: ci.yml" "$OUT"
check_not "C1 a workflow that does not run on pull requests is not counted" "deploy.yml" "$OUT"
check "C1 the mixed one counts its two" "acme/mixed (main at 0123456): 3 pull request workflows, 2 not ready." "$OUT"
check "C1 naming the one with no hand start" "  NOT READY: labels.yml: it has no workflow_dispatch trigger" "$OUT"
check "C1 and the one with no ahead input" "  NOT READY: build.yml: its workflow_dispatch declares no ahead input" "$OUT"
check "C1 a repository with no workflows is counted as none" "acme/none (main at 0123456): 0 pull request workflows, 0 not ready." "$OUT"
check "C1 the total counts each repository once, though two lists name one" "COUNT: 3 repositories read, 0 not read, 4 pull request workflows, 2 not ready." "$OUT"
check "C1 each says whether its hold is on" "Hold: off." "$OUT"
check "C1 both lists were read" "repos/dwright-pennie/repo-digest/contents/repos-weekly.json" "$(cat "$GH_DIR/calls")"

echo "C2 a count of zero exits 0, and only then"
world c2
repo acme/ready ci.yml ready_wf
repo acme/none
lists '{"owner":"acme","name":"ready"}' '{"owner":"acme","name":"none"}'
count
check_eq "C2 every workflow ready exits 0" "0" "$RC"
check "C2 and says so" "COUNT: 2 repositories read, 0 not read, 1 pull request workflow, 0 not ready." "$OUT"

echo "C3 a repository that could not be read is never counted as zero"
world c3
repo acme/ready ci.yml ready_wf
repo acme/hidden ci.yml ready_wf; printf 'nobody\n' > "$GH_DIR/repos/acme/hidden/account"
printf 'github.com\n  Logged in to github.com account home (keyring)\n  - Active account: true\n' > "$GH_DIR/auth-status"
lists '{"owner":"acme","name":"ready"},{"owner":"acme","name":"hidden"},{"owner":"acme","name":"gone"}' ''
count
check_eq "C3 a count with a repository not read exits 2, though every workflow read is ready" "2" "$RC"
check "C3 naming the repository no account could read" "NOT READ: acme/hidden: no account gh is logged in as here could read it" "$OUT"
check "C3 and the one GitHub does not have" "NOT READ: acme/gone:" "$OUT"
check "C3 and the total says how many" "COUNT: 1 repositories read, 2 not read" "$OUT"
world c3b
repo acme/broken ci.yml ready_wf; printf '[{"name":"ci.yml","type":"symlink"}]\n' > "$GH_DIR/repos/acme/broken/list-is"
count --repo acme/broken
check_eq "C3 a workflow that is a link is not read through" "2" "$RC"
check "C3 and is named as not read" "NOT READ: acme/broken: .github/workflows/ci.yml is not a plain file" "$OUT"
printf '{"message":"x"}\n' > "$GH_DIR/repos/acme/broken/list-is"
count --repo acme/broken
check_eq "C3 a list of workflows that is not a list is not read as none" "2" "$RC"
world c3c
repo acme/work ci.yml bare_wf; printf 'work\n' > "$GH_DIR/repos/acme/work/account"
printf 'github.com\n  Logged in to github.com account home (keyring)\n  - Active account: true\n  Logged in to github.com account work (keyring)\n  - Active account: false\n' > "$GH_DIR/auth-status"
count --repo acme/work
check_eq "C3 a repository only another account can read is counted through that account" "1" "$RC"
check "C3 with its workflow" "acme/work (main at 0123456): 1 pull request workflow, 1 not ready." "$OUT"

echo "C4 a list of repositories that could not be read counts nothing"
world c4
repo acme/ready ci.yml ready_wf
printf '{"repos":[{"owner":"acme","name":"ready"}]}\n' > "$GH_DIR/repos/dwright-pennie/repo-digest/files/repos.json"
count
check_eq "C4 with one list missing the count exits 2" "2" "$RC"
check "C4 naming the list" "repos-weekly.json could not be read from dwright-pennie/repo-digest" "$OUT"
check_not "C4 and no total is printed" "COUNT:" "$OUT"
lists 'not json' ''
count
check_eq "C4 a list that is not a list of repos is the same" "2" "$RC"

echo "C5 the count and the hold read one answer: what the count calls not ready is what the verdict holds"
world c5
repo acme/widget ci.yml ready_wf labels.yml bare_wf build.yml plain_wf
count --repo acme/widget
counted="$(printf '%s\n' "$OUT" | sed -n 's/^  NOT READY: \([^:]*\):.*/\1/p' | sort | tr '\n' ' ')"
R="$W/c5-repo"; git init -q "$R"; mkdir -p "$R/.github/workflows"
cp "$GH_DIR/repos/acme/widget/wf/"* "$R/.github/workflows/"
git -C "$R" add -A; git -C "$R" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m wf
git -C "$R" remote add origin https://github.com/acme/widget.git
printf 'acme/widget\t2026-12-23\t%s\t3\n' "$TIP" > "$W/c5-on.tsv"
VOUT="$(PR_OPENING_CHECK_HOLD_LIST="$W/c5-on.tsv" bash "$CHECK" verdict --dir "$R" --sha "$(git -C "$R" rev-parse HEAD)" 2>&1)"; VRC=$?
held="$(printf '%s\n' "$VOUT" | sed -n 's/^HELD BEFORE OPENING: \([^ ]*\) runs.*/\1/p' | sort | tr '\n' ' ')"
check_eq "C5 the verdict of those files, held, exits 8" "8" "$VRC"
check_eq "C5 the count names two" "build.yml labels.yml " "$counted"
check_eq "C5 and the verdict holds the same two" "$counted" "$held"

echo "C6 a repository's hold is switched on only once its count reads zero"
world c6
repo acme/mixed ci.yml ready_wf labels.yml bare_wf
count --switch-on acme/mixed
check_eq "C6 switching on a repository with a workflow not ready is refused" "1" "$RC"
check "C6 saying why" "NOT SWITCHED ON: acme/mixed has 1 pull request workflow the opening check cannot run ahead" "$OUT"
check_eq "C6 and the list is left as it was" "" "$(cat "$PR_OPENING_CHECK_HOLD_LIST")"
repo acme/hidden ci.yml ready_wf; printf 'nobody\n' > "$GH_DIR/repos/acme/hidden/account"
count --switch-on acme/hidden
check_eq "C6 switching on a repository that could not be read is refused" "2" "$RC"
check_eq "C6 and writes nothing" "" "$(cat "$PR_OPENING_CHECK_HOLD_LIST")"
repo acme/ready ci.yml ready_wf
count --switch-on acme/ready
check_eq "C6 switching on a repository whose count reads zero exits 0" "0" "$RC"
check "C6 it says it is on" "SWITCHED ON: acme/ready" "$OUT"
check_eq "C6 the list holds its line: the repository, the day, the commit counted and how many workflows" "acme/ready"$'\t'"$(python3 -c 'import time; print(time.strftime("%Y-%m-%d", time.localtime(1798000000)))')"$'\t'"$TIP"$'\t'"1" "$(cat "$PR_OPENING_CHECK_HOLD_LIST")"
count --switch-on Acme/Ready
check_eq "C6 switching it on again exits 0" "0" "$RC"
check "C6 saying it is on already" "already" "$OUT"
check_eq "C6 and adds no second line" "1" "$(grep -c . "$PR_OPENING_CHECK_HOLD_LIST")"
count --repo acme/ready
check "C6 the count then says its hold is on, and since when" "Hold: on since " "$OUT"
world c6b
repo acme/ready ci.yml ready_wf
export PR_OPENING_CHECK_HOLD_LIST="$W/c6b-loose.tsv"; : > "$PR_OPENING_CHECK_HOLD_LIST"
count --switch-on acme/ready
check_eq "C6 a list that is not a tracked file of a checkout is not written, since the sync would undo it" "2" "$RC"
check "C6 saying where to run it from" "a checkout of claude-config" "$OUT"
check_eq "C6 and it is left empty" "" "$(cat "$PR_OPENING_CHECK_HOLD_LIST")"
world c6c
repo acme/ready ci.yml ready_wf
printf 'acme/ready\n' > "$PR_OPENING_CHECK_HOLD_LIST"
count --repo acme/ready
check_eq "C6 a list with a line that carries no count behind it stops the count" "2" "$RC"
check "C6 naming the line" "line 1" "$OUT"

echo "C7 a repository whose opening check runs its own suites is named and not counted, and is never switched on"
world c7
repo acme/suites ci.yml ready_wf clock.yml plain_wf
mkdir -p "$GH_DIR/repos/acme/suites/files/payload/hooks"
: > "$GH_DIR/repos/acme/suites/files/payload/hooks/run-all-tests.sh"; : > "$GH_DIR/repos/acme/suites/files/payload/hooks/scanners-before-push.sh"
count --repo acme/suites
check_eq "C7 its workflow with no ahead input does not make the count fail" "0" "$RC"
check "C7 it is named with why it is not counted" "acme/suites (main at 0123456): 2 pull request workflows, not counted: its opening check runs its whole repository checks" "$OUT"
check "C7 and the workflow is still named" "clock.yml: its workflow_dispatch declares no ahead input" "$OUT"
check "C7 the total leaves its workflows out" "COUNT: 1 repositories read, 0 not read, 0 pull request workflows, 0 not ready." "$OUT"
count --switch-on acme/suites
check_eq "C7 it is never switched on" "1" "$RC"
check_eq "C7 and the list is left as it was" "" "$(cat "$PR_OPENING_CHECK_HOLD_LIST")"
rm -f "$GH_DIR/repos/acme/suites/files/payload/hooks/scanners-before-push.sh"
count --repo acme/suites
check_eq "C7 with one of the two marker files gone it is counted like any other" "1" "$RC"

echo "C8 every look at GitHub goes through the shared allowance"
world c8
repo acme/ready ci.yml ready_wf
printf '#!/usr/bin/env bash\ngha_gh(){ echo "allowance: stopped for merges" >&2; return 75; }\n' > "$W/no-allowance.sh"
mkdir -p "$W/c8-lib"; cp "$DIR/lib/"*.sh "$DIR/lib/"*.py "$W/c8-lib/" 2>/dev/null; cp "$W/no-allowance.sh" "$W/c8-lib/gh-allowance.sh"
: > "$W/c8-lib/pr-opening-hold.tsv"
OUT="$(PATH="$W/ghbin:$PATH" PR_OPENING_CHECK_HOLD_LIST="$W/c8-lib/pr-opening-hold.tsv" bash "$W/c8-lib/pr-opening-check.sh" count --repo acme/ready 2>&1)"; RC=$?
check_eq "C8 a count the allowance stops exits 2" "2" "$RC"
check "C8 saying the look was stopped for the allowance kept for merges" "NOT READ: acme/ready: the look at GitHub was stopped for the allowance kept for merges" "$OUT"
check_eq "C8 and gh itself was never run" "" "$(cat "$GH_DIR/calls")"

echo "C9 the list this repository ships switches on only repositories whose line carries its count"
SHIPPED="$DIR/lib/pr-opening-hold.tsv"
check_eq "C9 the list is there" "yes" "$([ -f "$SHIPPED" ] && echo yes || echo no)"
badline="$(awk -F'\t' 'NF && !(NF == 4 && $1 ~ /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/ && $2 ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ && length($3) == 40 && $3 !~ /[^0-9a-f]/ && $4 ~ /^[0-9]+$/) { print NR ": " $0 }' "$SHIPPED" 2>/dev/null)"
check_eq "C9 every line of it is a repository, a day, a commit and a count" "" "$badline"

echo "C10 a repository option given with no name is refused, never dropped"
world c10
repo acme/ready ci.yml ready_wf
lists '{"owner":"acme","name":"ready"}' ''
: > "$GH_DIR/calls"
count --switch-on ""
check_eq "C10 --switch-on with an empty name exits 2, where it ran a plain count" "2" "$RC"
check "C10 saying that none was given" "--switch-on takes a repository as <owner>/<name>, and none was given" "$OUT"
check_not "C10 and nothing is counted" "COUNT:" "$OUT"
count --switch-on
check_eq "C10 --switch-on as the last word exits 2" "2" "$RC"
check "C10 saying the same" "--switch-on takes a repository as <owner>/<name>, and none was given" "$OUT"
count --switch-on=
check_eq "C10 and so does --switch-on= with nothing after it" "2" "$RC"
count --repo "" --repo acme/ready
check_eq "C10 an empty --repo beside a named one exits 2, where the named one alone was counted" "2" "$RC"
check "C10 saying that one was given with no name" "--repo takes a repository as <owner>/<name>, and one was given with no name" "$OUT"
check_not "C10 and nothing is counted" "COUNT:" "$OUT"
count --repo=
check_eq "C10 --repo= with nothing after it exits 2" "2" "$RC"
check "C10 with the same words, not that the digest lists none" "--repo takes a repository as <owner>/<name>, and one was given with no name" "$OUT"
check_eq "C10 GitHub is never asked for any of these" "" "$(cat "$GH_DIR/calls")"
check_eq "C10 and the list is left as it was" "" "$(cat "$PR_OPENING_CHECK_HOLD_LIST")"
count --repo acme/ready
check_eq "C10 control: the named repository alone is counted" "0" "$RC"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
