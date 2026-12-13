#!/usr/bin/env bash
# This repository's own merge line switch, .claude/merge-ahead.json (claude-config#5018), held
# against the code that reads it rather than against a description of it: lib/merge-ahead.sh's
# enabled, the switch read it makes before every ahead test (through tick), its eligibility
# predicate, which the switch's reuse_inputs feed, and the workflows the switch names.
# tools/test-ci-reuse-green-tree.sh holds the same file against the reuse step, which reads its
# accounts.
#
# The switch is in its second stage: the line is on, the ahead test is on, and the spending brake is
# off, since this repository is public and every run prices at nothing. Leaving the brake on, or
# listing another account, is a decision of its own and changes what this suite states.
#
# Every rule is judged by one function, and that function is then run against copies of the switch
# with one thing wrong in each, so a rule that stopped judging is a failure here. GitHub is a fake
# gh on PATH that serves the switch and nothing else of use, so nothing reaches the network.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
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
command -v jq > /dev/null 2>&1 || {
  echo "SUITE-NOT-RUN jq is not installed, so the switch cannot be read"
  printf 'SUITE-RESULT passed=0 failed=0\n'
  exit 0
}

SWITCH="$ROOT/.claude/merge-ahead.json"
MA="${MERGE_AHEAD_UNDER_TEST:-$ROOT/payload/hooks/lib/merge-ahead.sh}"
WORKFLOWS="$ROOT/.github/workflows"
REUSE_HELPER="$ROOT/tools/ci-reuse-green-tree.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/merge-line-switch.XXXXXX")" || { echo "FAIL: no throwaway folder"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
trap 'rm -rf "$WORK"' EXIT

# The fake gh: the switch, raw, from $FAKE/switch.json (a 404 without one), and a repository that
# names no default branch, which is where a tick that got past its switch and its account stops.
mkdir -p "$WORK/bin"
cat > "$WORK/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE/calls"
case "${1:-} ${2:-}" in
  "api repos/acme/widget/contents/.claude/merge-ahead.json")
    if [ -f "$FAKE/switch.json" ]; then cat "$FAKE/switch.json"; else echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi ;;
  "api repos/acme/widget") printf '{}\n' ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 3 ;;
esac
GH
chmod +x "$WORK/bin/gh"
export PATH="$WORK/bin:$PATH"
# The allowance floor's state and the line's folder are this suite's own, never the Mac's.
export GH_ALLOWANCE_STATE_DIR="$WORK/allowance"; mkdir -p "$GH_ALLOWANCE_STATE_DIR"
unset GHA_RUN GHA_FAKE_ALLOWANCE GH_ALLOWANCE_FLOOR 2> /dev/null || true
export MWR_LINE_DIR="$WORK/line"
R=acme/widget
NOW=2000000000
# Who the switch lists, sorted: the accounts of the personal and the work MacBook. An account
# listed is one whose run started by hand a real run may stand on, so a change to the list is a
# decision of its own and changes this line with it.
ACCOUNTS="danwright32 dwright-pennie"

n=0
serve(){   # serve <switch text> -> a new fake GitHub whose main holds that switch
  n=$((n + 1)); export FAKE="$WORK/case$n"; mkdir -p "$FAKE"; : > "$FAKE/calls"
  printf '%s' "$1" > "$FAKE/switch.json"
}
tick_as(){ bash "$MA" tick --repo "$R" --pr 2 --holder-pr 1 --ticket 5 --pid "$$" --account "$1" --now "$NOW" 2> /dev/null; }
pr_json(){   # pr_json <number> <file>
  jq -nc --argjson n "$1" --arg f "$2" '{number: $n, head_repo: "acme/widget", author_is_bot: false, base: "main", draft: false,
    stacked: false, files: [$f], closes_design_issue: false, bypass_applies: true}'
}
eligible_touching(){   # eligible_touching <patterns, a JSON list> <the file the second pull request touches>
  jq -nc --argjson pats "$1" --argjson a "$(pr_json 1 README.md)" --argjson b "$(pr_json 2 "$2")" \
    '{repo: "acme/widget", default_branch: "main", approval_required: false, reuse_inputs: $pats,
      queue: {applied: true, queued: 0}, prs: [$a, $b]}' | bash "$MA" eligible 2> /dev/null
}
# The line's own rule for a workflow that declares the ahead input, taken from the script by name
# so it is never a second copy.
DECLARES="$(sed -n '/^declares_ahead(){/,/^}/p' "$MA")"
declares_ahead_real(){ ( eval "$DECLARES"; declares_ahead "$1" ) > /dev/null 2>&1; }

# What the reuse decision executes or reads in this repository, found from the code that decides:
#   every workflow file (the decision compares the whole folder's hash with main's, and tests.yml
#   holds the reuse step, the run's name and the record a green run leaves);
#   every file of this repository the reuse step of tests.yml runs;
#   every file the reuse helper reads through the contents API;
#   the file the line's script takes the pattern of a reuse line from, as its load_reuse_re names
#   it: the readers on the Mac judge by it whether a run stood on another.
reuse_reads(){
  local f
  for f in "$WORKFLOWS"/*; do [ -f "$f" ] && printf '.github/workflows/%s\n' "${f##*/}"; done
  # The step's own lines, without comments: the comment above the next step names that step's tools.
  awk '/^      - (name|uses): /{ on = 0 } /^        id: reuse$/{ on = 1 } on && !/^[[:space:]]*#/' "$WORKFLOWS/tests.yml" \
    | grep -oE '(tools|payload|tests)/[A-Za-z0-9_./-]+' | sort -u
  grep -oE 'contents/[^?" ]+' "$REUSE_HELPER" | sed 's|^contents/||' | sort -u | while IFS= read -r f; do
    [ -f "$ROOT/$f" ] && printf '%s\n' "$f"
  done
  sed -n '/^load_reuse_re(){/,/^}/p' "$MA" | sed -n 's|^ *\. "\$LIB_DIR/\([A-Za-z0-9_.-]*\)".*|payload/hooks/lib/\1|p' | while IFS= read -r f; do
    [ -f "$ROOT/$f" ] && printf '%s\n' "$f"
  done
}
READS="$(reuse_reads)"

# faults <switch text> -> one line for each thing wrong with it, nothing for a switch that is right.
faults(){
  local sw="$1" got a wf f pats accounts first brake="$MWR_LINE_DIR/acme/widget/brake"
  printf '%s' "$sw" | jq -e 'type == "object"' > /dev/null 2>&1 || { echo "it is not a JSON object"; return 0; }
  serve "$sw"
  got="$(bash "$MA" enabled --repo "$R" 2> /dev/null)"
  [ "$got" = "enabled: on switched-on read=clean calls=1" ] || echo "enabled answered '$got', not on"
  # The stage: the line on and the ahead test on. An account the switch does not list is refused
  # by name, which only a switch the line reads as right, with the ahead test on, reaches.
  serve "$sw"
  got="$(tick_as an-account-the-switch-does-not-list)"
  case "$got" in
    "tick: off account-not-listed calls=1") ;;
    "tick: off ahead-off calls=1") echo "the ahead test is not on: a tick answered '$got'" ;;
    *) echo "the switch is not one the line accepts: a tick answered '$got'" ;;
  esac
  accounts="$(printf '%s' "$sw" | jq -r 'if (.accounts | type) == "array" then .accounts[] | strings else empty end' 2> /dev/null)"
  [ -n "$accounts" ] || echo "it lists no account"
  got="$(printf '%s' "$sw" | jq -r 'if (.accounts | type) == "array" then .accounts | map(tostring) | sort | join(" ") else "not a list" end' 2> /dev/null)"
  [ "$got" = "$ACCOUNTS" ] || echo "the accounts it lists are '$got', not '$ACCOUNTS'"
  while IFS= read -r a; do
    [ -n "$a" ] || continue
    serve "$sw"
    got="$(tick_as "$a")"
    [ "$got" = "tick: unreadable api-error repository calls=2" ] || echo "the account $a is not taken past the switch: a tick answered '$got'"
  done <<< "$accounts"
  # The brake: off. A brake standing on this Mac holds a tick under the same switch saying nothing
  # of the brake, which is asked first so the standing brake is known to count in this suite, and
  # must not hold a tick under the switch as it is.
  first="$(head -1 <<< "$accounts")"
  if [ -n "$first" ]; then
    mkdir -p "${brake%/*}"
    printf 'until %s\nsince %s\nwhy held by this suite\n' "$((NOW + 1000))" "$((NOW - 100))" > "$brake"
    serve "$(printf '%s' "$sw" | jq -c 'del(.brake)')"
    got="$(tick_as "$first")"
    [ "$got" = "tick: off brake until=$((NOW + 1000)) calls=1" ] \
      || echo "a brake standing in this suite does not hold a tick under this switch with its brake setting taken out, so whether the switch turns the brake off was not measured: a tick answered '$got'"
    printf 'until %s\nsince %s\nwhy held by this suite\n' "$((NOW + 1000))" "$((NOW - 100))" > "$brake"
    serve "$sw"
    got="$(tick_as "$first")"
    [ "$got" = "tick: unreadable api-error repository calls=2" ] || echo "the brake is not off: with a brake standing on this Mac a tick answered '$got'"
    rm -f "$brake"
  fi
  while IFS= read -r wf; do
    [ -n "$wf" ] || continue
    if [ ! -f "$WORKFLOWS/$wf" ]; then echo "the workflow $wf is not a file in .github/workflows"
    elif ! declares_ahead_real "$WORKFLOWS/$wf"; then echo "the workflow $wf does not declare the ahead input"; fi
  done <<< "$(printf '%s' "$sw" | jq -r '(.workflows // [])[] | strings' 2> /dev/null)"
  pats="$(printf '%s' "$sw" | jq -c '.reuse_inputs // []' 2> /dev/null)"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    got="$(eligible_touching "$pats" "$f")"
    [ "$got" = "eligible: no reuse-input:2 all=reuse-input:2" ] || echo "a pull request touching $f, which the reuse decision executes or reads, is not ruled out: eligible answered '$got'"
  done <<< "$READS"
  got="$(eligible_touching "$pats" payload/hooks/lib/merge-ahead.sh)"
  [ "$got" = "eligible: yes" ] || echo "a pull request touching no reuse input is ruled out: eligible answered '$got'"
}

# ---- 1. what the reuse decision reads was found, never an empty list judged as covered ----
for must in .github/workflows/tests.yml tools/ci-reuse-green-tree.sh .claude/merge-ahead.json payload/hooks/lib/reuse-outcome.sh; do
  if grep -qxF -- "$must" <<< "$READS"; then check "#5018 $must is found among what the reuse decision executes or reads" ok
  else check "#5018 $must is found among what the reuse decision executes or reads" "found only: $(tr '\n' ' ' <<< "$READS")"; fi
done
[ -n "$DECLARES" ] && check "#5018 the line's rule for a workflow declaring the ahead input is read from lib/merge-ahead.sh" ok \
  || check "#5018 the line's rule for a workflow declaring the ahead input is read from lib/merge-ahead.sh" "lib/merge-ahead.sh defines no declares_ahead"

# ---- 2. this repository's switch, as it stands ----
if [ ! -f "$SWITCH" ]; then
  check "#5018 this repository's switch (.claude/merge-ahead.json) turns the line and the ahead test on with the brake off, in a shape the line accepts" "there is no $SWITCH"
  REAL=""
else
  REAL="$(cat "$SWITCH")"
  got="$(faults "$REAL")"
  check "#5018 this repository's switch (.claude/merge-ahead.json) turns the line and the ahead test on with the brake off, in a shape the line accepts" "${got:-ok}"
fi

# ---- 3. the same rules, each seen to refuse a switch with one thing wrong ----
# refuses <name> <jq filter that breaks the switch> <words the fault must hold>
refuses(){
  local got
  if [ -z "$REAL" ]; then check "$1" "there is no switch to break"; return; fi
  got="$(faults "$(printf '%s' "$REAL" | jq -c "$2")")"
  case "$got" in *"$3"*) check "$1" ok ;; *) check "$1" "expected a fault holding '$3', got: ${got:-none}" ;; esac
}
refuses "#5018 a switch with the ahead test off is not this stage" '.testAhead = false' "the ahead test is not on"
refuses "#5018 a switch that does not say the ahead test is on is not this stage" 'del(.testAhead)' "the ahead test is not on"
refuses "#5018 a switch that says nothing of the brake leaves it on, and is not this stage" 'del(.brake)' "the brake is not off"
refuses "#5018 a switch that only sets the brake's level leaves it on, and is not this stage" '.brake = {tolerance: 5}' "the brake is not off"
refuses "#5018 a switch whose brake is misspelled is one the line refuses, never a brake that is off" '.brake = "of"' "is not one the line accepts"
refuses "#5018 a switch that is off is refused" '.enabled = false' "enabled answered"
refuses "#5018 a depth the line has not built is refused" '.depth = 3' "is not one the line accepts"
refuses "#5018 a switch with no depth is refused" 'del(.depth)' "is not one the line accepts"
refuses "#5018 a switch naming no workflow is refused" '.workflows = []' "is not one the line accepts"
refuses "#5018 a workflow that is not in this repository is refused" '.workflows += ["no-such-workflow.yml"]' "no-such-workflow.yml is not a file"
refuses "#5018 a workflow that does not declare the ahead input is refused" '.workflows += ["account-limits-app.yml"]' "account-limits-app.yml does not declare the ahead input"
refuses "#5018 a switch listing no account is refused" '.accounts = []' "it lists no account"
refuses "#5018 a switch listing another account in place of the two is refused" '.accounts = ["someone-else"]' "the accounts it lists are"
refuses "#5018 a switch listing a third account is refused" '.accounts += ["a-third-account"]' "the accounts it lists are"
refuses "#5018 a switch listing one of the two accounts alone is refused" '.accounts = ["danwright32"]' "the accounts it lists are"
refuses "#5018 a switch with no reuse inputs is refused" 'del(.reuse_inputs)' "is not one the line accepts"
refuses "#5018 a switch that lets a change to the reuse helper be tested ahead is refused" '.reuse_inputs -= ["tools/ci-reuse-green-tree.sh"]' "touching tools/ci-reuse-green-tree.sh"
refuses "#5018 a switch that lets a change to a workflow be tested ahead is refused" '.reuse_inputs -= [".github/workflows/*"]' "touching .github/workflows/tests.yml"
refuses "#5018 a switch that lets a change to the switch itself be tested ahead is refused" '.reuse_inputs -= [".claude/merge-ahead.json"]' "touching .claude/merge-ahead.json"
refuses "#5018 a switch that lets a change to the reuse line's pattern be tested ahead is refused" '.reuse_inputs -= ["payload/hooks/lib/reuse-outcome.sh"]' "touching payload/hooks/lib/reuse-outcome.sh"
refuses "#5018 a switch that rules every pull request out is refused" '.reuse_inputs += ["*"]' "touching no reuse input is ruled out"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
