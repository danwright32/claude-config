#!/usr/bin/env bash
#
# test-check-work-names-merge.sh: the merge gate that refuses a pull request whose title, description
# or commit messages name a work organisation, in a repository that guards its files against them
# (claude-config#1995).
#
# Every case runs the REAL hook with a fake `gh` first on PATH and the REAL lib/work-names.py, so
# what is tested is the gate's own reading of GitHub's answer, not a rewrite of its logic here (L52).
# The scanner's rule has its own suite, test-work-names.sh; this one is about the gate around it:
# which repositories it judges, which commands, what it asks GitHub, and that it refuses rather than
# passes whenever it cannot tell (L98, L490).
#
# The organisation is an invented one, handed to the scanner by hash (WORK_NAMES_EXTRA_HASHES), and
# the registry reader is a stub, so nothing here depends on what this Mac's registry holds. No work
# organisation or repository name belongs in this file. The merge command is assembled from $MERGE
# rather than written out, because writing it literally trips the merge gates on the way in.

set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The one pipe here (a clock file that is a pipe) is made by lib/fifo-gate.sh, which holds it open
# until the hang ceiling (lib/hang-wait.sh).
. "$HOOK_DIR/lib/hang-wait.sh" && . "$HOOK_DIR/lib/fifo-gate.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh or lib/fifo-gate.sh could not be read, so this suite's pipe would have no keeper."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
HOOK="$HOOK_DIR/check-work-names-merge.sh"
MERGE="gh pr me""rge"
passed=0
failed=0
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }
pass() { passed=$((passed + 1)); }

# Named with no "merge" in it: the gate's first filter is that word anywhere in the payload.
WORK="$(mktemp -d "${TMPDIR:-/tmp}/work-names-gate-test.XXXXXXXX")" || WORK=""
case "${WORK%/}" in
  ''|/|"${HOME%/}") echo "$(basename "$0"): refusing to run: throwaway directory came back as '$WORK'." >&2; exit 2 ;;
esac
trap 'rm -rf "$WORK"' EXIT

# The gate's own limits, read from its source rather than written out again here (claude-config#2243),
# so a change to one moves every expectation built on it, and what can still fail on such a change is
# the check against something the gate does not hold: the timeout settings.hooks.json registers it
# with (section 3). Each is one whole line of the gate. A line rewritten past recognition stops the
# suite naming it, never leaves an expectation built on nothing (L100).
# The number is printed and the caller captures it, never set through printf -v "$1": a helper
# binding its caller's variable by a name only running can tell leaves the Slack drafts gate sure of
# no variable past its first call, so every path sourced after it was refused unread (#2538).
gate_number() {  # gate_number <extended regex for its whole line>: the number its one group captures
  sed -n -E "s/$1/\1/p" "$HOOK"
}
gate_whole() {  # gate_whole <what it is> <value read>: stops the suite unless the value is one whole number
  case "$2" in
    ''|*[!0-9]*)
      echo "  FAIL: $1 could not be read from check-work-names-merge.sh as one whole number (got [$2]), so nothing built on it can be checked"
      printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$((failed + 1))"
      exit 1 ;;
  esac
}
READ_CAP="$(gate_number '^READ_BUDGET_CAP=([0-9]+)$')"
gate_whole "the read budget cap" "$READ_CAP"
READ_DEFAULT="$(gate_number '^READ_DEADLINE="\$\(mt_gate_read_budget "\$\{WN_MERGE_READ_BUDGET_SECONDS:-\}" ([0-9]+)\)"$')"
gate_whole "the default read budget" "$READ_DEFAULT"
LIST_SECONDS="$(gate_number '^repos_budget=\$\(\( READ_DEADLINE \+ ([0-9]+) - SECONDS \)\)$')"
gate_whole "the seconds the work repository list is given after the reads" "$LIST_SECONDS"
# The budget the reads get when none is set is the default held to the cap, and the work repository
# list is handed what is left of that plus its own seconds: these are the most it can be handed.
READ_USED=$(( READ_DEFAULT < READ_CAP ? READ_DEFAULT : READ_CAP ))
LIST_MOST=$(( READ_USED + LIST_SECONDS ))
LIST_MOST_CAPPED=$(( READ_CAP + LIST_SECONDS ))

FAKE_HASH="$(printf '%s' "acme-hq" | shasum -a 256 | cut -d' ' -f1)"
printf 'console.log(JSON.stringify({state: "missing", file: "/nowhere/repos.local.json"}))\n' > "$WORK/registry-missing.js"
printf 'console.log("not json")\n' > "$WORK/registry-broken.js"
# The work repository list the fake gh answers with: an invented owner and repository, neither of
# which is the acme/widget the pull requests below come from.
printf '{"repos":[{"owner":"Globex-Corp","name":"halcyon"}]}\n' > "$WORK/list.json"

# A checkout of acme/widget, and a fake gh whose answers are chosen here: the pull request from
# $FAKE_PR_JSON, and the scanner at its base present unless FAKE_SCOPE says absent or fails.
mkdir -p "$WORK/repo" "$WORK/bin"
( cd "$WORK/repo" && git init -q && git remote add origin "https://github.com/acme/widget.git" )
cat > "$WORK/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_GH_LOG"
case "$*" in
  # The work repository list (claude-config#2111), from $FAKE_LIST; every name in it is invented.
  *"contents/repos.json"*)
    [ -f "${FAKE_LIST:-}" ] || { printf 'gh: Not Found (HTTP 404)\n' >&2; exit 1; }
    cat "$FAKE_LIST" ;;
  *"auth status"*) printf 'Logged in to github.com account danwright32 (keyring)\n' ;;
  *"auth token -u "*) printf 'tok\n' ;;
  *"pr view"*)
    # A read that "took" until the hook's clock read FAKE_CLOCK_AT_VIEW, written where the hook reads
    # its test clock (WN_MERGE_CLOCK_FILE), so no case waits in real time (claude-config#2169, L524).
    if [ -n "${FAKE_CLOCK_AT_VIEW+set}" ]; then printf '%s\n' "$FAKE_CLOCK_AT_VIEW" > "$WN_MERGE_CLOCK_FILE"; fi
    if [ -n "${FAKE_PR_ERR:-}" ]; then printf '%s\n' "$FAKE_PR_ERR" >&2; exit 1; fi
    cat "$FAKE_PR_JSON" ;;
  *"/contents/payload/hooks/lib/work-names.py"*)
    if [ -n "${FAKE_CLOCK_AT_SCOPE+set}" ]; then printf '%s\n' "$FAKE_CLOCK_AT_SCOPE" > "$WN_MERGE_CLOCK_FILE"; fi
    case "${FAKE_SCOPE:-present}" in
      absent) printf 'gh: Not Found (HTTP 404)\n' >&2; exit 1 ;;
      fails) printf 'gh: Bad Gateway (HTTP 502)\n' >&2; exit 1 ;;
      *) printf '{"name":"work-names.py"}\n' ;;
    esac ;;
  *"/compare/"*)
    asked="$*"; page="${asked##*page=}"
    if [ -n "${FAKE_CLOCK_AT_PAGE+set}" ] && [ "$page" = "${FAKE_CLOCK_PAGE:-1}" ]; then printf '%s\n' "$FAKE_CLOCK_AT_PAGE" > "$WN_MERGE_CLOCK_FILE"; fi
    if [ "$page" = "${FAKE_PAGE_ERR_AT:-}" ] && [ ! -f "${FAKE_PAGE_ERR_ONCE:-/nowhere/never}" ]; then
      [ -z "${FAKE_PAGE_ERR_ONCE:-}" ] || : > "$FAKE_PAGE_ERR_ONCE"
      printf '%s\n' "$FAKE_PAGE_ERR" >&2; exit 1
    fi
    if [ -f "$FAKE_PAGES/page-$page.json" ]; then cat "$FAKE_PAGES/page-$page.json"; else cat "$FAKE_PAGES/past-the-end.json"; fi ;;
  "api repos/acme/widget/pulls/7")
    if [ -n "${FAKE_PULL_ERR:-}" ]; then printf '%s\n' "$FAKE_PULL_ERR" >&2; exit 1; fi
    cat "$FAKE_PAGES/pull.json" ;;
  *"api graphql"*) printf '%s\n' "${FAKE_NODE_JSON:-}" ;;
esac
SH
chmod +x "$WORK/bin/gh"

pr_json() {  # $1 = title, $2 = body, $3 = second commit's body ; $4 = url
  python3 -c '
import json, sys
commits = [
    {"oid": "1a2b3c4d5e6f7a8b9c0d", "messageHeadline": "Add the reader", "messageBody": "refs widget#3"},
    {"oid": "5d6e7f8a9b0c1d2e3f4a", "messageHeadline": "Quote the refusal", "messageBody": sys.argv[3]},
]
print(json.dumps({"number": 7, "url": sys.argv[4], "baseRefOid": "b0b0b0b0b0b0b0b0b0b0",
                  "title": sys.argv[1], "body": sys.argv[2], "commits": commits}))
' "$1" "$2" "$3" "${4:-https://github.com/acme/widget/pull/7}"
}

# run_hook <command> [VAR=value ...] ; prints the hook's stdout and stderr, sets hook_rc.
# HOOK_TESTS_RUNNING=1 is what run-all-tests.sh exports to every suite, and the gate honours its
# WN_MERGE_SCANNER seam only with it (claude-config#2217). It is set here as well so the suite run
# on its own behaves as it does inside a full run; a case after it in "$@" can clear it.
run_hook() {
  local cmd="$1"; shift
  : > "$WORK/gh.log"
  rm -f "$WORK/clock" "$WORK/budget"
  # HOOK_ALARM bounds one run in seconds, for a case whose looser gate would hang rather than fail.
  local alarm=()
  [ -n "${HOOK_ALARM:-}" ] && alarm=(perl -e 'alarm shift; exec @ARGV' "$HOOK_ALARM")
  hook_out="$(printf '{"tool_input":{"command":%s},"cwd":%s}' \
      "$(printf '%s' "$cmd" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
      "$(printf '%s' "$WORK/repo" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
    | ( cd "$WORK/repo" && env PATH="$WORK/bin:$PATH" FAKE_PR_JSON="$WORK/pr.json" FAKE_GH_LOG="$WORK/gh.log" FAKE_LIST="$WORK/list.json" \
          FAKE_PAGES="$WORK/pages" \
          WORK_NAMES_EXTRA_HASHES="$FAKE_HASH" WORK_NAMES_REGISTRY_READER="$WORK/registry-missing.js" \
          WN_MERGE_SLEEP=true HOOK_TESTS_RUNNING=1 WN_MERGE_CLOCK_FILE="$WORK/clock" STUB_BUDGET_FILE="$WORK/budget" \
          "$@" ${alarm[@]+"${alarm[@]}"} bash "$HOOK" 2>&1 ))"
  hook_rc=$?
}
denied() { local re='"permissionDecision": *"deny"'; [[ "$hook_out" =~ $re ]]; }
says() { [[ "$hook_out" == *"$1"* ]]; }
expect_deny() {  # $1 = description, $2 = a needle the refusal must carry
  if denied && says "$2"; then pass; else fail "$1: wanted a refusal carrying [$2], got (exit $hook_rc): $hook_out"; fi
}
expect_allow() {  # $1 = description
  if [ "$hook_rc" -eq 0 ] && ! denied; then pass; else fail "$1: wanted an allow, got (exit $hook_rc): $hook_out"; fi
}
never_repeats() {  # $1 = description
  if [[ "$(printf '%s' "$hook_out" | tr '[:upper:]' '[:lower:]')" == *"acme-hq"* ]]; then fail "$1: the refusal repeated the name: $hook_out"; else pass; fi
}

echo "work names: the merge gate"

if [ ! -f "$HOOK" ]; then
  fail "$HOOK is missing"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
  exit 1
fi

# 1. The rule, over each thing a squash merge publishes.
pr_json "Add the Acme-HQ reader" "Adds the reader." "clean" > "$WORK/pr.json"
run_hook "$MERGE 7 --squash"
expect_deny "a title naming a work organisation" "title:1: a work organisation name"
expect_deny "the refusal carries the message check's own remedy" "never write owner/name#123 or name#123"
expect_deny "and how to fix a title" "gh pr edit 7"
never_repeats "a title refusal"
pr_json "Add the reader" "Adds the reader.

Seen in https://github.com/ACME-HQ/widget/pull/9" "clean" > "$WORK/pr.json"
run_hook "$MERGE 7 --squash"
expect_deny "a description naming one" "description:3: a work organisation name"
never_repeats "a description refusal"
pr_json "Add the reader" "Adds the reader." "it named acme-hq/widget#4 in the fixture" > "$WORK/pr.json"
run_hook "$MERGE 7 --squash"
expect_deny "a commit message naming one, which a squash merge copies into main" "commit 5d6e7f8:3: a work organisation name"
expect_deny "and how to reword a pushed commit" "force push"
if says "commit 1a2b3c4:"; then fail "a clean commit was named too: $hook_out"; else pass; fi
# The base the scanner is looked for at is the pull request's own base commit.
if grep -q 'contents/payload/hooks/lib/work-names.py?ref=b0b0b0b0b0b0b0b0b0b0' "$WORK/gh.log"; then pass; else fail "the scope was not read at the base commit: $(cat "$WORK/gh.log")"; fi

# A work REPOSITORY in a commit message is published by the squash merge just as an organisation is,
# so the messages are checked against the work repository list too (claude-config#2111), in prose.
pr_json "Add the reader" "Adds the reader." "copied from the Halcyon checkout" > "$WORK/pr.json"
run_hook "$MERGE 7 --squash"
expect_deny "a commit message naming a listed work repository" "commit 5d6e7f8:3: a work repository or owner name"
expect_deny "and the refusal says repository" "names a work organisation or repository"
if [[ "$(printf '%s' "$hook_out" | tr '[:upper:]' '[:lower:]')" == *"halcyon"* ]]; then fail "the refusal repeated the repository: $hook_out"; else pass; fi
if says "commit 1a2b3c4:"; then fail "a clean commit was named too: $hook_out"; else pass; fi
pr_json "Move it to globex-corp/thing" "Adds the reader." "clean" > "$WORK/pr.json"
run_hook "$MERGE 7 --squash"
expect_deny "a title naming a listed work owner" "title:1: a work repository or owner name"
# Cannot tell is refused, never passed (L98, L345).
pr_json "Add the reader" "Adds the reader." "clean" > "$WORK/pr.json"
run_hook "$MERGE 7 --squash" FAKE_LIST="$WORK/no-such-list.json"
expect_deny "a work repository list that cannot be read refuses the merge" "work repository list"
expect_deny "as the scanner giving no verdict" "gave no verdict"
# Under 3 seconds of the budget left for the list is refused before the scanner starts, since a hook
# killed at its timeout gives no verdict at all. The default read budget leaves the list LIST_MOST
# seconds from the hook's start, and a scope read that "took" until 2 seconds before that leaves 2,
# so the list is never asked for. The scope read moves the hook's clock through its test clock file
# rather than sleeping, so the case runs at once and the same under load (claude-config#2169, L290,
# L524). Every number here is one this test or the hook sets, not measured.
run_hook "$MERGE 7 --squash" FAKE_CLOCK_AT_SCOPE=$(( LIST_MOST - 2 ))
expect_deny "under 3 seconds left for the work repository list refuses the merge" "had no time left to be read"
if grep -q 'contents/payload/hooks/lib/work-names.py' "$WORK/gh.log"; then pass; else fail "the late case never reached the scope read: $(cat "$WORK/gh.log")"; fi
if grep -q 'contents/repos.json' "$WORK/gh.log"; then fail "the list was read with no budget left for it: $(cat "$WORK/gh.log")"; else pass; fi
run_hook "$MERGE 7 --squash"
expect_allow "(control) clean text with the list read merges"

# The repository the pull request belongs to is not a work name for being a checkout on the work
# MacBook's own project list (claude-config#4852). Its messages name it, as "refs widget#3" does in
# every pull request here, so the gate hands the scanner that repository (--posted-to) and its name
# is left out where that list alone gave it. The same name on the work repository list or among the
# project hashes is still refused, and so is another project only that list holds.
mkdir -p "$WORK/ownlist"
printf '%s\n' "## Projects" "" "On Dans-MacBook-Pro:" \
  "- Its projects are work repositories, so they are listed in that Mac's own @projects.local.txt instead." "" \
  "## Writing Style" > "$WORK/ownlist/CLAUDE.md"
printf 'Mac: Dans-MacBook-Pro\n- `~/Apps/widget`: a checkout of the repository merged into\n- `~/Apps/Quillfeather`: a work app\n' > "$WORK/ownlist/projects.local.txt"
OWN_LIST=(WORK_NAMES_PROJECT_LIST="$WORK/ownlist/CLAUDE.md" WORK_NAMES_PROJECT_HASHES="")
pr_json "Add the reader" "Adds the reader." "clean" > "$WORK/pr.json"
run_hook "$MERGE 7 --squash" "${OWN_LIST[@]}"
expect_allow "#4852 a commit message naming only the repository merged into passes, with that repository on the work MacBook's own list"
pr_json "Add the reader" "Adds the reader." "as the Quillfeather checkout has it" > "$WORK/pr.json"
run_hook "$MERGE 7 --squash" "${OWN_LIST[@]}"
expect_deny "#4852 another project only that list holds is still refused" "commit 5d6e7f8:3:"
if says "commit 1a2b3c4:"; then fail "#4852 the commit naming only the repository merged into was named too: $hook_out"; else pass; fi
pr_json "Add the reader" "Adds the reader." "clean" > "$WORK/pr.json"
printf '{"repos":[{"owner":"Globex-Corp","name":"halcyon"},{"owner":"Globex-Corp","name":"widget"}]}\n' > "$WORK/list-widget.json"
run_hook "$MERGE 7 --squash" "${OWN_LIST[@]}" FAKE_LIST="$WORK/list-widget.json"
expect_deny "#4852 the repository merged into is still refused where the work repository list holds its name" "commit 1a2b3c4:3: a work repository or owner name"
WIDGET_HASH="$(printf '%s' "widget" | shasum -a 256 | cut -d' ' -f1)"
run_hook "$MERGE 7 --squash" WORK_NAMES_PROJECT_LIST="$WORK/ownlist/CLAUDE.md" WORK_NAMES_PROJECT_HASHES="$WIDGET_HASH"
expect_deny "#4852 and where a project hash holds it" "commit 1a2b3c4:3:"

# The test clock can only move the hook's clock FORWARD, so whoever can set WN_MERGE_CLOCK_FILE (any
# process whose environment the hook inherits) can make the gate refuse sooner, never later: what the
# list read is handed is never more than the real clock leaves (claude-config#2169). Each case reads
# that hand off through a stub scanner that records WORK_NAMES_REPOS_BUDGET_SECONDS and passes.
printf 'import os\nopen(os.environ["STUB_BUDGET_FILE"], "w").write(os.environ.get("WORK_NAMES_REPOS_BUDGET_SECONDS", "unset"))\n' > "$WORK/scanner-stub.py"
budget_at_most() {  # $1 = description, $2 = the most the list read may be handed
  local got; got="$(cat "$WORK/budget" 2>/dev/null)"
  case "$got" in
    ''|*[!0-9]*) fail "$1: the list read was handed [${got:-nothing}], wanted at most $2 (exit $hook_rc): $hook_out" ;;
    *) if [ "$got" -le "$2" ]; then pass; else fail "$1: the list read was handed $got seconds, more than $2"; fi ;;
  esac
}
stub_run() { run_hook "$MERGE 7 --squash" WN_MERGE_SCANNER="$WORK/scanner-stub.py" "$@"; }
stub_run FAKE_CLOCK_AT_SCOPE=20
budget_at_most "a clock moved forward to 20 leaves the list at most $(( LIST_MOST - 20 )) of the $LIST_MOST seconds" $(( LIST_MOST - 20 ))
stub_run FAKE_CLOCK_AT_VIEW=14 FAKE_CLOCK_AT_SCOPE=0
budget_at_most "a later, earlier reading never moves the clock back" $(( LIST_MOST - 14 ))
stub_run FAKE_CLOCK_AT_SCOPE=-100
budget_at_most "a negative reading is ignored, never a longer budget" "$LIST_MOST"
stub_run FAKE_CLOCK_AT_VIEW=14 FAKE_CLOCK_AT_SCOPE=99999999999999999999
budget_at_most "a reading too long to be a clock, which bash would wrap to 0, is ignored" $(( LIST_MOST - 14 ))
stub_run FAKE_CLOCK_AT_VIEW=14 FAKE_CLOCK_AT_SCOPE=1000
budget_at_most "a reading of four digits or more is out of range and ignored" $(( LIST_MOST - 14 ))
stub_run FAKE_CLOCK_AT_VIEW=14 FAKE_CLOCK_AT_SCOPE=" 3"
budget_at_most "a reading that is not plain digits is ignored" $(( LIST_MOST - 14 ))
# Text that bash arithmetic would run as a command is never evaluated: a subscript of a set variable,
# since under the hook's set -u an unset one stops the shell before the subscript runs.
stub_run FAKE_CLOCK_AT_SCOPE="SECONDS[\$(touch $WORK/clock-ran)]"
if [ -e "$WORK/clock-ran" ]; then fail "a test clock reading ran as a command"; rm -f "$WORK/clock-ran"; else pass; fi
budget_at_most "and that reading is ignored" "$LIST_MOST"
# A clock file that is not a regular file is never opened: a fifo with no writer would hold the hook
# until its timeout, and a hook killed there gives no verdict at all. The alarm bounds a looser gate:
# one that opens this pipe and reads it is held at the read, since nothing is ever written to it.
fifo_gate_make "$WORK/clock-fifo"
HOOK_ALARM=10 stub_run WN_MERGE_CLOCK_FILE="$WORK/clock-fifo"
budget_at_most "a fifo for a clock file is ignored, never waited on" "$LIST_MOST"
# The read budget's cap (claude-config#2217) holds for what the list read is handed, not only for
# what the refusal says: a budget of 100 or merge-when-ready.sh's 90 still leaves the list at most
# the cap plus the list's own seconds (LIST_MOST_CAPPED), with the test clock moved or not. Every
# number here is one this test or the hook sets, not measured.
stub_run WN_MERGE_READ_BUDGET_SECONDS=100 FAKE_CLOCK_AT_SCOPE=20
budget_at_most "a budget past the cap leaves the list no more than the cap does" $(( LIST_MOST_CAPPED - 20 ))
stub_run MT_GATE_READ_BUDGET_SECONDS=90
budget_at_most "merge-when-ready.sh's budget leaves the list no more than the cap does" "$LIST_MOST_CAPPED"
# And the stub scanner these cases use is the gate's verdict only under the test marker: with it
# cleared, the gate's own scanner judges and the stub never runs (claude-config#2217).
stub_run HOOK_TESTS_RUNNING=
if [ -e "$WORK/budget" ]; then fail "the stub scanner ran without the test marker: $(cat "$WORK/budget")"; else pass; fi

# Every route to a merge.
pr_json "Add the Acme-HQ reader" "Adds the reader." "clean" > "$WORK/pr.json"
run_hook "gh api -X PUT repos/acme/widget/pulls/7/merge -f merge_method=squash"
expect_deny "a merge through the REST API is judged the same" "title:1"
run_hook "env GH_TOKEN=x $MERGE 7 --squash"
expect_deny "a merge behind env is judged the same" "title:1"
run_hook "$MERGE 7 --repo acme/widget --squash"
expect_deny "a merge naming its repository is judged the same" "title:1"
# No override: another gate's word does not clear it, and nor does any skip word.
run_hook "SKIP_CLOSING_CHECK=1 SKIP_SCANNERS_CHECK=1 $MERGE 7 --squash"
expect_deny "another gate's override does not clear a privacy refusal" "title:1"

# 2. What it leaves alone.
pr_json "Add the reader" "Adds the reader. Part of widget#3." "refs widget#5" > "$WORK/pr.json"
run_hook "$MERGE 7 --squash"
expect_allow "a pull request that names no organisation"
pr_json "Add the Acme-HQ reader" "Adds the reader." "clean" > "$WORK/pr.json"
run_hook "$MERGE 7 --squash" FAKE_SCOPE=absent
expect_allow "a repository whose base holds no work names scanner is not judged"
run_hook "gh pr view 7 --json body"
expect_allow "a command that merges nothing"
if [ -s "$WORK/gh.log" ]; then fail "a command that merges nothing still asked GitHub: $(cat "$WORK/gh.log")"; else pass; fi

# 3. Cannot tell is never "nothing wrong" (L98, L490).
CLOCK_HELD="SECONDS=-100000"
run_hook "$MERGE 7 --squash" FAKE_SCOPE=fails SECONDS=1000
expect_deny "(control) the gate's read budget is timed on the SECONDS a case starts it with" "this hook's read budget of $READ_USED seconds was spent"
run_hook "$MERGE 7 --squash" FAKE_SCOPE=fails WN_MERGE_READ_TRIES=3 "$CLOCK_HELD"
expect_deny "a scope read that keeps failing is a refusal" "Cannot tell"
tries="$(grep -c 'contents/payload' "$WORK/gh.log")"
if [ "$tries" -ge 3 ]; then pass; else fail "a transient scope failure was asked $tries times, wanted 3"; fi
run_hook "$MERGE 7 --squash" FAKE_PR_ERR="HTTP 401: Bad credentials (https://api.github.com/graphql)"
expect_deny "GitHub refusing the pull request read is a refusal" "Cannot tell"
run_hook "$MERGE 7 --squash" FAKE_PR_ERR="GraphQL: Could not resolve to a PullRequest with the number of 7. (repository.pullRequest)"
expect_deny "a pull request GitHub does not have is named, with where it was looked for" "acme/widget"
pr_json "Add the reader" "Adds the reader." "clean" "https://github.com/someone/else/pull/7" > "$WORK/pr.json"
run_hook "$MERGE 7 --squash"
expect_deny "an answer about another repository is refused" "someone/else"
printf '%s' '{"number":7,"url":"https://github.com/acme/widget/pull/7","baseRefOid":"b0b0","title":"t","body":"b"}' > "$WORK/pr.json"
run_hook "$MERGE 7 --squash"
expect_deny "an answer with no commit list cannot be judged" "Cannot tell"
pr_json "Add the reader" "Adds the reader." "clean" > "$WORK/pr.json"
run_hook "$MERGE 7 --squash" WORK_NAMES_REGISTRY_READER="$WORK/registry-broken.js"
expect_deny "a scanner that cannot judge refuses rather than passes" "gave no verdict"
run_hook "$MERGE 7 --squash" WN_MERGE_SCANNER="$WORK/no-such-scanner.py"
expect_deny "a missing scanner refuses rather than passes" "no-such-scanner.py is missing"

# Its test seams hold only under its tests, and its read budget stays inside its timeout
# (claude-config#2217). The hook reads Claude Code's own environment, so a scanner named there would
# be the verdict on every merge, and a budget past the timeout lets the hook be killed mid read.
# Outside its tests the scanner's own seams are ignored too (claude-config#2231), so the invented
# organisation is nobody's there: these cases name the listed work owner instead, which the scanner
# matches through the work repository list the fake gh serves, and run with an empty HOME so this
# Mac's own dev update registry plays no part.
printf 'import sys\nsys.exit(0)\n' > "$WORK/scanner-passes.py"
mkdir -p "$WORK/empty-home"
pr_json "Move it to globex-corp/thing" "Adds the reader." "clean" > "$WORK/pr.json"
run_hook "$MERGE 7 --squash" WN_MERGE_SCANNER="$WORK/scanner-passes.py" HOOK_TESTS_RUNNING= HOME="$WORK/empty-home"
expect_deny "outside its tests, a scanner named in the environment is not the verdict" "title:1: a work repository or owner name"
run_hook "$MERGE 7 --squash" WN_MERGE_SCANNER="$WORK/scanner-passes.py" HOOK_TESTS_RUNNING=0 HOME="$WORK/empty-home"
expect_deny "nor with the test marker set to anything but 1" "title:1: a work repository or owner name"
run_hook "$MERGE 7 --squash" WN_MERGE_SCANNER="$WORK/scanner-passes.py"
expect_allow "(control) under its tests the named scanner is the verdict, so the seam still works"
pr_json "Add the reader" "Adds the reader." "clean" > "$WORK/pr.json"
run_hook "$MERGE 7 --squash" WN_MERGE_SCANNER="$WORK/no-such-scanner.py" HOOK_TESTS_RUNNING= HOME="$WORK/empty-home"
expect_allow "outside its tests the gate's own scanner judges, whatever file the environment names"
# The scanner's own registry reader, named in the gate's environment, is not asked outside its tests
# either: one that answers "nothing registered" would empty the registry half of every real merge.
printf 'require("fs").writeFileSync(process.env.READER_RAN, "ran"); console.log(JSON.stringify({state: "missing", file: "/nowhere/repos.local.json"}))\n' > "$WORK/marking-reader.js"
rm -f "$WORK/reader-ran"
run_hook "$MERGE 7 --squash" WORK_NAMES_REGISTRY_READER="$WORK/marking-reader.js" READER_RAN="$WORK/reader-ran" HOOK_TESTS_RUNNING= HOME="$WORK/empty-home"
expect_allow "(control) clean text outside its tests merges with the real registry reader"
if [ -e "$WORK/reader-ran" ]; then fail "outside its tests the gate's scanner ran a registry reader named in the environment"; else pass; fi
rm -f "$WORK/reader-ran"
run_hook "$MERGE 7 --squash" WORK_NAMES_REGISTRY_READER="$WORK/marking-reader.js" READER_RAN="$WORK/reader-ran"
if [ -e "$WORK/reader-ran" ]; then pass; else fail "(control) under its tests the named registry reader is asked: $hook_out"; fi

# The retry settings hold only under its tests too, and the wait between reads is capped whoever set
# it (claude-config#2231): a wait or a count of tries named in Claude Code's environment could hold
# the hook past its timeout, and a gate killed there gives no verdict at all. Each wait is read off a
# sleep that records what it was asked for and returns at once, so no case waits in real time (L524).
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1" >> "$SLEPT_FILE"\n' > "$WORK/record-sleep"
chmod +x "$WORK/record-sleep"
# WN_MERGE_SLEEP is honoured only under its tests as well (claude-config#2317), so outside them the
# gate runs the sleep on its PATH: here a copy of the recording sleep, first on the PATH, so those
# cases record their waits too and still never wait in real time.
mkdir -p "$WORK/sleep-bin"
cp "$WORK/record-sleep" "$WORK/sleep-bin/sleep"
slept_run() {
  rm -f "$WORK/slept"
  run_hook "$MERGE 7 --squash" FAKE_SCOPE=fails WN_MERGE_SLEEP="$WORK/record-sleep" SLEPT_FILE="$WORK/slept" "$CLOCK_HELD" \
    PATH="$WORK/sleep-bin:$WORK/bin:$PATH" "$@"
  slept="$(cat "$WORK/slept" 2>/dev/null | tr '\n' ' ')"
}
# Outside its tests a sleep named in the environment is never run (claude-config#2317): it is a
# command the gate runs between reads, so one that never returns would hold the gate past its
# timeout, where it is killed and gives no verdict. The sleep on the PATH waits instead.
printf '#!/usr/bin/env bash\nprintf "ran %%s\\n" "$1" >> "$DECOY_RAN"\n' > "$WORK/decoy-sleep"
chmod +x "$WORK/decoy-sleep"
for marker in "" 0; do
  rm -f "$WORK/decoy-ran"
  slept_run WN_MERGE_SLEEP="$WORK/decoy-sleep" DECOY_RAN="$WORK/decoy-ran" HOOK_TESTS_RUNNING="$marker"
  if [ -e "$WORK/decoy-ran" ]; then fail "outside its tests (marker '$marker') a sleep named in the environment ran: $(cat "$WORK/decoy-ran")"; else pass; fi
  if [ "$slept" = "2 2 " ]; then pass; else fail "outside its tests (marker '$marker') the sleep on the PATH waits between reads: slept [$slept], wanted [2 2 ]"; fi
done
rm -f "$WORK/decoy-ran"
slept_run WN_MERGE_SLEEP="$WORK/decoy-sleep" DECOY_RAN="$WORK/decoy-ran"
if [ -e "$WORK/decoy-ran" ]; then pass; else fail "(control) under its tests the sleep named in the environment is the one run"; fi
slept_run WN_MERGE_READ_TRIES=1 HOOK_TESTS_RUNNING=
expect_deny "outside its tests a count of tries named in the environment is not honoured" "(3 tries, 15 seconds)"
tries="$(grep -c 'contents/payload' "$WORK/gh.log")"
if [ "$tries" -eq 3 ]; then pass; else fail "outside its tests the scope was asked $tries times, wanted the default 3"; fi
slept_run WN_MERGE_READ_RETRY_SECONDS=4 HOOK_TESTS_RUNNING=
if [ "$slept" = "2 2 " ]; then pass; else fail "outside its tests a wait named in the environment was honoured: slept [$slept], wanted the default [2 2 ]"; fi
slept_run WN_MERGE_READ_RETRY_SECONDS=4 HOOK_TESTS_RUNNING=0
if [ "$slept" = "2 2 " ]; then pass; else fail "nor with the test marker set to anything but 1: slept [$slept]"; fi
slept_run WN_MERGE_READ_TRIES=2 WN_MERGE_READ_RETRY_SECONDS=3
if [ "$slept" = "3 " ]; then pass; else fail "(control) under its tests the retry settings are its own: slept [$slept], wanted [3 ]"; fi
slept_run WN_MERGE_READ_TRIES=2 WN_MERGE_READ_RETRY_SECONDS=12
if [ "$slept" = "5 " ]; then pass; else fail "a wait past the cap is clamped to 5 seconds: slept [$slept]"; fi
slept_run WN_MERGE_READ_TRIES=2 WN_MERGE_READ_RETRY_SECONDS=123456789012345678901234567890
if [ "$slept" = "5 " ]; then pass; else fail "a wait too long for the shell's arithmetic is clamped too: slept [$slept]"; fi
if says "integer expression expected"; then fail "a wait too long for the shell's arithmetic reached a comparison: $hook_out"; else pass; fi
slept_run WN_MERGE_READ_TRIES=2 WN_MERGE_READ_RETRY_SECONDS=03
if [ "$slept" = "3 " ]; then pass; else fail "a wait padded with zeros is read as its value: slept [$slept]"; fi
slept_run WN_MERGE_READ_TRIES=2 WN_MERGE_READ_RETRY_SECONDS=soon
if [ "$slept" = "2 " ]; then pass; else fail "a wait that is not a number is not believed, and the default holds: slept [$slept]"; fi

# The budget, read off the refusal a scope read that keeps failing gives, which names it. The cases
# below ask for 90 and more to be clamped and for 5 to be kept, so they test the clamp only while the
# cap sits between the two.
if [ 5 -lt "$READ_CAP" ] && [ "$READ_CAP" -lt 90 ]; then pass; else fail "the read budget cap of $READ_CAP is not between the 5 these cases keep and the 90 they clamp, so they no longer test the clamp"; fi
run_hook "$MERGE 7 --squash" FAKE_SCOPE=fails WN_MERGE_READ_TRIES=3 WN_MERGE_READ_BUDGET_SECONDS=100 "$CLOCK_HELD"
expect_deny "a read budget past the cap is clamped to it" "(3 tries, $READ_CAP seconds)"
run_hook "$MERGE 7 --squash" FAKE_SCOPE=fails WN_MERGE_READ_TRIES=3 MT_GATE_READ_BUDGET_SECONDS=90 "$CLOCK_HELD"
expect_deny "so is the budget merge-when-ready.sh hands every gate" "(3 tries, $READ_CAP seconds)"
run_hook "$MERGE 7 --squash" FAKE_SCOPE=fails WN_MERGE_READ_TRIES=3 WN_MERGE_READ_BUDGET_SECONDS=123456789012345678901234567890 "$CLOCK_HELD"
expect_deny "a budget too long for the shell's arithmetic is clamped too" "(3 tries, $READ_CAP seconds)"
if says "integer expression expected"; then fail "a budget too long for the shell's arithmetic reached a comparison: $hook_out"; else pass; fi
run_hook "$MERGE 7 --squash" FAKE_SCOPE=fails WN_MERGE_READ_TRIES=3 WN_MERGE_READ_BUDGET_SECONDS=lots MT_GATE_READ_BUDGET_SECONDS=-5 "$CLOCK_HELD"
expect_deny "a budget that is not a number is not believed, and the read still refuses" "(3 tries, $READ_USED seconds)"
run_hook "$MERGE 7 --squash" FAKE_SCOPE=fails WN_MERGE_READ_TRIES=3 WN_MERGE_READ_BUDGET_SECONDS=5 "$CLOCK_HELD"
expect_deny "(control) a budget under the cap is still the test's own" "(3 tries, 5 seconds)"
run_hook "$MERGE 7 --squash" FAKE_SCOPE=fails WN_MERGE_READ_TRIES=3 WN_MERGE_READ_BUDGET_SECONDS=0005 "$CLOCK_HELD"
expect_deny "a budget padded with zeros is read as its value, not clamped for its length" "(3 tries, 5 seconds)"
run_hook "$MERGE 7 --squash" WN_MERGE_READ_BUDGET_SECONDS=08
expect_allow "a budget with a leading zero is read in base ten, not crashed on"
pr_json "Add the Acme-HQ reader" "Adds the reader." "clean" > "$WORK/pr.json"
run_hook "$MERGE 7 --squash" WN_MERGE_READ_BUDGET_SECONDS=lots MT_GATE_READ_BUDGET_SECONDS=lots
expect_deny "a budget that is not a number never opens the gate" "title:1: a work organisation name"
# The cap is held below the timeout the gate is registered with, less the seconds the work
# repository list is given after it: a gate killed at its timeout gives no verdict of its own. All
# three numbers are settings, not measured. The cap and the list's seconds are read from the gate
# (READ_CAP, LIST_SECONDS) and the timeout from settings.hooks.json, which the gate never reads, so
# this is the check that fails when either of the gate's numbers grows past it (claude-config#2243,
# L721).
. "$HOOK_DIR/lib/settings-file.sh"
timeout="$(jq -r '[.. | objects | select((.command? // "") | endswith("/check-work-names-merge.sh")) | .timeout] | first // empty' "$(hook_settings_file "$HOOK_DIR/..")" 2>/dev/null)"
case "$timeout" in
  ''|*[!0-9]*) fail "no timeout for check-work-names-merge.sh could be read from settings.hooks.json (got '$timeout')" ;;
  *) if [ "$LIST_MOST_CAPPED" -lt "$timeout" ]; then pass; else fail "the read budget cap of $READ_CAP plus the list's $LIST_SECONDS seconds is not inside the registered timeout of $timeout"; fi ;;
esac

# 4. One pull request per command: the text read is one pull request's (claude-config#1062).
run_hook "$MERGE 7 --squash && $MERGE 8 --squash"
expect_deny "a command merging two pull requests" "Cannot judge"

# 5. Without its readers (claude-config#480, #486).
. "$HOOK_DIR/lib/no-python-path.sh"
NOREADER="$WORK/noreader"
npp_build_bin "$NOREADER"
run_hook "$MERGE 7 --squash" PATH="$NOREADER"
if [ "$hook_rc" -eq 2 ] && says "jq or python3"; then pass; else fail "with neither jq nor python3 a merge is refused naming them, got (exit $hook_rc): $hook_out"; fi
run_hook "git status" PATH="$NOREADER"
if [ "$hook_rc" -eq 0 ]; then pass; else fail "with neither jq nor python3 a command naming no merge is let through, got (exit $hook_rc): $hook_out"; fi
NOPY="$WORK/nopy"
npp_build_bin "$NOPY" jq
ln -s "$WORK/bin/gh" "$NOPY/gh"
TOOL_MERGE="bash scripts/merge-when-green.sh 7"
pr_json "Add the reader" "Adds the reader." "clean" > "$WORK/pr.json"
run_hook "$TOOL_MERGE" PATH="$NOPY"
expect_deny "with no python3 a pull request in a guarded repository is refused, not passed unread" "python3"
run_hook "$TOOL_MERGE" PATH="$NOPY" FAKE_SCOPE=absent
expect_allow "with no python3 a repository that is not guarded loses nothing"

cat > "$WORK/long-pr.py" <<'PY'
import json, os, shutil, sys

work, n = sys.argv[1], int(sys.argv[2])
opt = dict(a.split("=", 1) for a in sys.argv[3:])
PAGE = 100


def sha(i):
    return "%07x" % (i + 1) + "c" * 33


commits = [{"sha": sha(i), "commit": {"message": "Step\n\nrefs widget#3"}} for i in range(n)]
if "named" in opt:
    commits[int(opt["named"])]["commit"]["message"] = "Quote the refusal\n\nit named acme-hq/widget#4 in the fixture"
if "odd" in opt:
    commits[int(opt["odd"])]["commit"]["message"] = opt["oddtext"].replace("NUL", "\x00").replace("NL", "\n")
if "twice" in opt:
    commits[int(opt["twice"])] = dict(commits[int(opt["twice"]) - 1])
head = sha(n - 1)
listed = commits[:n - int(opt.get("short", 0))]
stated = int(opt.get("stated", n))

pages = os.path.join(work, "pages")
shutil.rmtree(pages, ignore_errors=True)
os.makedirs(pages)
for start in range(0, len(listed), PAGE):
    number = start // PAGE + 1
    total = int(opt["page2stated"]) if number == 2 and "page2stated" in opt else stated
    answer = {"total_commits": total, "commits": listed[start:start + PAGE]}
    if opt.get("shapeless") == str(number):
        answer = {"message": "nothing a commit list could be read from"}
    with open(os.path.join(pages, "page-%d.json" % number), "w") as f:
        json.dump(answer, f)
with open(os.path.join(pages, "past-the-end.json"), "w") as f:
    json.dump({"total_commits": stated, "commits": []}, f)
with open(os.path.join(pages, "pull.json"), "w") as f:
    json.dump({"head": {"sha": opt.get("pullhead", head)}, "commits": int(opt.get("pullcount", n))}, f)

view_commits = []
for c in commits[:PAGE]:
    headline, _, body = c["commit"]["message"].partition("\n\n")
    view_commits.append({"oid": c["sha"], "messageHeadline": headline, "messageBody": body})
view = {"number": 7, "url": "https://github.com/acme/widget/pull/7", "baseRefOid": "b0b0b0b0b0b0b0b0b0b0",
        "headRefOid": head, "title": "Add the reader", "body": "Adds the reader.", "commits": view_commits}
if "nohead" in opt:
    del view["headRefOid"]
with open(os.path.join(work, "pr.json"), "w") as f:
    json.dump(view, f)
PY
long_pr() { python3 "$WORK/long-pr.py" "$WORK" "$@"; }
asked() { grep -c -- "$1" "$WORK/gh.log"; }
no_old_advice() {  # $1 = description
  if says "Squash" || says "force push"; then fail "$1: the refusal still says to squash or force push: $hook_out"; else pass; fi
}

pr_json "Add the reader" "Adds the reader." "clean" > "$WORK/pr.json"
run_hook "$MERGE 7 --squash"
short_calls="$(wc -l < "$WORK/gh.log" | tr -d ' ')"
long_pr 99
run_hook "$MERGE 7 --squash"
expect_allow "99 clean commits pass"
if [ "$(wc -l < "$WORK/gh.log" | tr -d ' ')" = "$short_calls" ] && [ "$(asked '/compare/')" = 0 ] && [ "$(asked 'pulls/7')" = 0 ]; then pass
else fail "a pull request under 100 commits cost a request a short one does not ($short_calls calls for two commits): $(cat "$WORK/gh.log")"; fi
long_pr 99 named=98
run_hook "$MERGE 7 --squash"
expect_deny "the last of 99 commits naming a work organisation is refused from the one answer" "commit 0000063:3: a work organisation name"
long_pr 99 odd=50 oddtext='SteadyNLNLoneNULtwo'
run_hook "$MERGE 7 --squash"
expect_allow "a NUL inside a clean message of a short pull request does not cut the scanner's stream short"

long_pr 100
run_hook "$MERGE 7 --squash"
expect_allow "100 clean commits, as many as gh's one page holds, pass once every one is read"
if [ "$(asked 'page=1')" = 1 ] && [ "$(asked '/compare/')" = 1 ] && [ "$(asked 'pulls/7')" = 1 ]; then pass
else fail "100 commits are one page and one read of the pull request after it: $(cat "$WORK/gh.log")"; fi
long_pr 150
run_hook "$MERGE 7 --squash"
expect_allow "150 clean commits pass, counted as 150 though every one carries the same message"
if grep -q 'compare/b0b0b0b0b0b0b0b0b0b0\.\.\.0000096c.*page=2$' "$WORK/gh.log" && [ "$(asked '/compare/')" = 2 ]; then pass
else fail "150 commits are two pages between the base and the head the answer named: $(cat "$WORK/gh.log")"; fi
long_pr 150 named=120
run_hook "$MERGE 7 --squash"
expect_deny "a work organisation named only in commit 121 of 150 is refused, naming that commit" "commit 0000079:3: a work organisation name"
never_repeats "a refusal of a commit past the first page"
long_pr 300 named=270
run_hook "$MERGE 7 --squash"
expect_deny "a work organisation named only in commit 271 of 300 is refused, naming that commit" "commit 000010f:3: a work organisation name"
long_pr 150 odd=119 oddtext='He said "stop"NLNLlineNULcommit 0000001NULNLNLsee acme-hq/widget#4'
run_hook "$MERGE 7 --squash"
expect_deny "a quote, a newline and a NUL inside a message stay that commit's text" "commit 0000078:5: a work organisation name"
if says "commit 0000001:"; then fail "a NUL inside a message started a text of its own: $hook_out"; else pass; fi

long_pr 150 stated=160
run_hook "$MERGE 7 --squash"
expect_deny "a total GitHub states that the pages do not reach is refused" "GitHub states 160 commits"
expect_deny "and says how many were listed" "its pages listed 150"
no_old_advice "a list that is not whole"
long_pr 150 short=30
run_hook "$MERGE 7 --squash"
expect_deny "a second page that ends early is refused" "its pages listed 120"
long_pr 150 stated=140
run_hook "$MERGE 7 --squash"
expect_deny "more commits listed than the total states is refused" "its pages listed 150"
long_pr 150 page2stated=151
run_hook "$MERGE 7 --squash"
expect_deny "a total that differs between two pages is refused" "150 commits on page 1 and 151 on page 2"
long_pr 150 twice=120
run_hook "$MERGE 7 --squash"
expect_deny "a commit listed twice is refused, since another may be missing" "only 149 of them are distinct"
long_pr 150 shapeless=2
run_hook "$MERGE 7 --squash"
expect_deny "a page carrying no commit list is refused" "carried no total and commit list"
expect_deny "and says how far the reading got" "100 of 150 read"
long_pr 150 nohead=1
run_hook "$MERGE 7 --squash"
expect_deny "100 commits or more with no head commit named cannot be read page by page" "named no head commit"
if [ "$(asked '/compare/')" = 0 ]; then pass; else fail "pages were asked for with no head to read them at: $(cat "$WORK/gh.log")"; fi

long_pr 150
run_hook "$MERGE 7 --squash" FAKE_PAGE_ERR_AT=2 FAKE_PAGE_ERR="gh: Unprocessable Entity (HTTP 422)"
expect_deny "a page GitHub refuses is refused, naming the page" "page 2 of the commits"
expect_deny "with what GitHub said" "HTTP 422"
expect_deny "and how far the reading got" "100 of 150 read"
no_old_advice "a failed page"
if [ "$(asked 'page=2')" = 1 ]; then pass; else fail "a page GitHub refused was asked for again: $(cat "$WORK/gh.log")"; fi
run_hook "$MERGE 7 --squash" FAKE_PAGE_ERR_AT=1 FAKE_PAGE_ERR="gh: Not Found (HTTP 404)"
expect_deny "a comparison GitHub does not have is refused, never read as no commits" "GitHub has nothing at page 1 of the commits"
run_hook "$MERGE 7 --squash" FAKE_PAGE_ERR_AT=2 FAKE_PAGE_ERR="gh: Bad Gateway (HTTP 502)" WN_MERGE_READ_TRIES=3 "$CLOCK_HELD"
expect_deny "a page that fails on every try is refused" "page 2 of the commits"
expect_deny "as GitHub not answering within the budget" "did not answer within this hook's read budget"
if [ "$(asked 'page=2')" = 3 ]; then pass; else fail "a page that failed transiently was not asked for 3 times: $(cat "$WORK/gh.log")"; fi
rm -f "$WORK/failed-once"
run_hook "$MERGE 7 --squash" FAKE_PAGE_ERR_AT=2 FAKE_PAGE_ERR="gh: Bad Gateway (HTTP 502)" FAKE_PAGE_ERR_ONCE="$WORK/failed-once" WN_MERGE_READ_TRIES=3 "$CLOCK_HELD"
expect_allow "a page that fails once and then answers is read"
if [ "$(asked 'page=2')" = 2 ]; then pass; else fail "the page that failed once was not asked for twice: $(cat "$WORK/gh.log")"; fi

long_pr 150 pullhead=9999999ddddddddddddddddddddddddddddddddd
run_hook "$MERGE 7 --squash"
expect_deny "a head that moved while the pages were read is refused" "head was 0000096 when its commits were read and is 9999999 now"
no_old_advice "a head that moved"
long_pr 150 pullcount=151
run_hook "$MERGE 7 --squash"
expect_deny "a pull request stating another count than the pages is refused" "GitHub states 151 commits on PR #7 and 150 between"
long_pr 150
run_hook "$MERGE 7 --squash" FAKE_PULL_ERR="gh: Unprocessable Entity (HTTP 422)"
expect_deny "a pull request that cannot be read again after its commits is refused" "asked again after its commits were read"
expect_deny "saying what is then not known" "Whether a push arrived"
printf '{"head":{},"commits":150}\n' > "$WORK/pages/pull.json"
run_hook "$MERGE 7 --squash"
expect_deny "a second answer naming no head is refused" "named no head commit and commit count"

long_pr 150
run_hook "$MERGE 7 --squash" FAKE_CLOCK_PAGE=1 FAKE_CLOCK_AT_PAGE=$(( READ_USED + 1 ))
expect_deny "time running out between two pages is refused" "ran out before page 2 of the commits"
expect_deny "saying how far the reading got" "100 of 150 read"
no_old_advice "time running out"
if [ "$(asked 'page=2')" = 0 ]; then pass; else fail "a page was asked for after the read budget was spent: $(cat "$WORK/gh.log")"; fi
run_hook "$MERGE 7 --squash" FAKE_CLOCK_PAGE=2 FAKE_CLOCK_AT_PAGE=$(( READ_USED + 1 ))
expect_deny "time running out before the pull request is read again is refused" "ran out before PR #7 in acme/widget, asked again"
run_hook "$MERGE 7 --squash" FAKE_CLOCK_PAGE=2 FAKE_CLOCK_AT_PAGE=$(( READ_USED ))
expect_allow "pages that end on the last second of the budget are read, and the list still has its time"

echo
echo "passed: $passed   failed: $failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
