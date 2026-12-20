#!/usr/bin/env bash
#
# test-block-red-merge.sh: the merge gate, including the rule that a repo
# carrying the commit pinned merge tool must use it (PostRoll #711).
#
# Every case runs the real hook with a fake `gh` first on PATH, so what is
# tested is the hook's own reading of an answer rather than a rewrite of its
# logic living here (L52).

set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/block-red-merge.sh"

# The gate asks a read again after a transient failure (#1081), waiting through BRM_SLEEP. Every case
# here gets a sleep that only logs its argument, so no case waits on a clock (L524, L290), and the
# cases about retrying read how many waits there were from BRM_SLEEP_LOG.
SLEEP_DIR="$(mktemp -d)"
trap 'rm -rf "$SLEEP_DIR"' EXIT
# The refused sign ins this suite fakes are recorded here, never as this Mac's (claude-config#1626).
export MT_SIGNIN_LEDGER_DIR="$SLEEP_DIR/gh-signin"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1" >> "${BRM_SLEEP_LOG:-/dev/null}"\n' > "$SLEEP_DIR/fake-sleep"
chmod +x "$SLEEP_DIR/fake-sleep"
export BRM_SLEEP="$SLEEP_DIR/fake-sleep"
unset BRM_READ_TRIES BRM_READ_RETRY_SECONDS MWR_DELETE_BRANCH MT_GATE_READ_BUDGET_SECONDS 2>/dev/null || true
# The retries' BUDGET is measured on the real clock from the hook's start (the shell's SECONDS), and
# the fake sleep above stops none of that clock. So every case gets a budget no run of this suite can
# spend, and a case counting retries counts retries, however loaded the Mac is (claude-config#3220:
# at 7:27 PM ET on 2026-11-17 a loaded Mac spent the gate's own 12 seconds before a retry, and a case
# expecting two waits saw one). The cases about the budget itself set it, unset it for the gate's
# default, or set the hook's clock (clock_at, below), each saying which.
export BRM_READ_BUDGET_SECONDS=3600
# Starts the hook's clock N seconds in: bash reads BASH_ENV before the hook's first line, so SECONDS
# there reads N plus the real time spent, and a budget can be tested spent without waiting for it.
clock_at() {  # $1 = seconds ; prints a BASH_ENV file
  printf 'SECONDS=%s\n' "$1" > "$SLEEP_DIR/clock-$1"; printf '%s' "$SLEEP_DIR/clock-$1"
}
passed=0
failed=0

fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }
pass() { passed=$((passed + 1)); }

# A throwaway repo, optionally carrying the merge tool, and a fake gh whose
# answer this test chooses.
make_repo() {  # $1 = with-tool | without-tool | with-ci | with-ci-not-on-prs ; $2 = rollup json
  local dir; dir=$(mktemp -d)
  mkdir -p "$dir/repo/.git" "$dir/bin"
  if [ "$1" = "with-ci" ]; then
    mkdir -p "$dir/repo/.github/workflows"
    printf 'name: tests\non:\n  pull_request:\njobs:\n  t:\n    runs-on: ubuntu-latest\n' \
      > "$dir/repo/.github/workflows/tests.yml"
  fi
  if [ "$1" = "with-ci-not-on-prs" ]; then
    mkdir -p "$dir/repo/.github/workflows"
    printf 'name: nightly\non:\n  schedule:\n    - cron: "0 3 * * *"\njobs:\n  t:\n    runs-on: ubuntu-latest\n' \
      > "$dir/repo/.github/workflows/nightly.yml"
  fi
  if [ "$1" = "with-tool" ]; then
    mkdir -p "$dir/repo/tools"
    printf '#!/usr/bin/env python3\n' > "$dir/repo/tools/wait_for_checks.py"
  fi
  if [ "$1" = "with-npm-tool" ]; then
    mkdir -p "$dir/repo/.github/scripts"
    printf '#!/usr/bin/env bash\n' > "$dir/repo/.github/scripts/merge-pr.sh"
  fi
  cat > "$dir/bin/gh" <<EOF
#!/usr/bin/env bash
case "\$*" in
  *"/compare/"*)
    printf '%s\n' "\$*" >> "\${GH_COMPARE_LOG:-/dev/null}"
    if [ -n "\${GH_COMPARE_FAIL:-}" ]; then echo "gh: Server Error (HTTP 500)" >&2; exit 1; fi
    if [ -n "\${GH_COMPARE_FAILS:-}" ] && [ -s "\$GH_COMPARE_FAILS" ]; then
      head -1 "\$GH_COMPARE_FAILS" >&2; tail -n +2 "\$GH_COMPARE_FAILS" > "\$GH_COMPARE_FAILS.t"; mv "\$GH_COMPARE_FAILS.t" "\$GH_COMPARE_FAILS"; exit 1
    fi
    if [ -n "\${GH_COMPARE_JSON:-}" ]; then printf '%s\n' "\$GH_COMPARE_JSON"
    else printf '%s\n' '{"status":"ahead","ahead_by":1,"behind_by":0}'; fi
    ;;
  *"/actions/runs"*)
    # The workflow runs for the head (#1087): GH_RUNS_JSON, or none; GH_RUNS_FAILS is a file of
    # errors, one spent per call, so a read can fail some number of times and then answer (#1081).
    printf '%s\n' "\$*" >> "\${GH_RUNS_LOG:-/dev/null}"
    if [ -n "\${GH_RUNS_FAILS:-}" ] && [ -s "\$GH_RUNS_FAILS" ]; then
      head -1 "\$GH_RUNS_FAILS" >&2; tail -n +2 "\$GH_RUNS_FAILS" > "\$GH_RUNS_FAILS.t"; mv "\$GH_RUNS_FAILS.t" "\$GH_RUNS_FAILS"; exit 1
    fi
    if [ -n "\${GH_RUNS_JSON:-}" ]; then printf '%s\n' "\$GH_RUNS_JSON"
    else printf '%s\n' '{"total_count":0,"workflow_runs":[]}'; fi
    ;;
  *"pr view"*)
    printf '%s\n' "\$*" >> "\${GH_VIEW_LOG:-/dev/null}"
    if [ -n "\${GH_VIEW_FAILS:-}" ] && [ -s "\$GH_VIEW_FAILS" ]; then
      head -1 "\$GH_VIEW_FAILS" >&2; tail -n +2 "\$GH_VIEW_FAILS" > "\$GH_VIEW_FAILS.t"; mv "\$GH_VIEW_FAILS.t" "\$GH_VIEW_FAILS"; exit 1
    fi
    cat <<'JSON'
$2
JSON
  ;;
esac
EOF
  chmod +x "$dir/bin/gh"
  printf '%s' "$dir"
}

run_hook() {  # $1 = repo dir, $2 = command ; prints the hook's stdout
  printf '{"tool_input":{"command":%s},"cwd":%s}' \
    "$(printf '%s' "$2" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
    "$(printf '%s' "$1/repo" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
    | (cd "$1/repo" && PATH="$1/bin:$PATH" bash "$HOOK")
}

# The commit the rollup was read for. The gate now has to hand it to the merge, so it is a
# fixture value rather than an incidental one (#345).
HEAD_SHA='a1b2c3d4e5f60718293a4b5c6d7e8f9012345678'
GREEN='{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[{"name":"tests","conclusion":"SUCCESS"}],"headRefOid":"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678"}'
RED='{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[{"name":"tests","conclusion":"FAILURE"}],"headRefOid":"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678"}'
# Green, but gh did not say which commit it was green FOR. The gate cannot pin what it cannot
# read, and it must not merge unpinned in silence either (#345).
GREEN_NO_HEAD='{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[{"name":"tests","conclusion":"SUCCESS"}]}'
# A pull request with NO checks at all. GitHub answers this way for two very different reasons,
# and the gate has to tell them apart (claude-config#131).
NONE_CLEAN='{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[],"mergeable":"MERGEABLE"}'
NONE_CONFLICTING='{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[],"mergeable":"CONFLICTING"}'
NONE_UNKNOWN='{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[],"mergeable":"UNKNOWN"}'

# Matched with the shell's own builtins, WITHOUT a pipe, deliberately. A producer piped into a
# quiet grep is the short circuiting shape test-pipefail-shortcircuit.sh ratchets down: the reader
# leaves on its first match, the producer dies of SIGPIPE, and under `set -o pipefail` the pipeline
# reports a failure that never happened (L183).
#
# Converted HERE because this is the file new hook suites are started from, and a clone copies the
# pattern as first written: on 2026-08-31 test-changelog-tag.sh arrived carrying two of these,
# byte identical to this file, and turned main red. Converting the template is what stops it
# happening again, which is the class rather than the instance (L501, L30).
denied() { local re='"permissionDecision": *"deny"'; [[ "$1" =~ $re ]]; }

says() {  # $1 = the hook output, $2 = a LITERAL needle, matched case insensitively
  local was=0 found
  # `nocasematch` is a shell wide setting, so it is restored rather than switched off: leaving it
  # clear would be a silent change to any caller that had set it (L509). Restored by shopt itself
  # rather than an eval of what `shopt -p` printed, which the Slack drafts gate cannot follow, so it
  # stopped reading every variable of this suite (claude-config#2683).
  shopt -q nocasematch && was=1
  shopt -s nocasematch
  # "$2" is quoted, so a needle is a literal here where `grep -qi` read it as a regex.
  [[ "$1" == *"$2"* ]] && found=0 || found=1
  [ "$was" = 1 ] || shopt -u nocasematch
  return "$found"
}

holds() {  # $1 = the hook output, $2 = a LITERAL needle, matched case sensitively
  case "$1" in *"$2"*) return 0 ;; *) return 1 ;; esac
}

echo "block-red-merge: the commit pinned rule (#711)"

# 1. The rule itself: a repo carrying the tool must merge through it.
dir=$(make_repo with-tool "$GREEN")
out=$(run_hook "$dir" "gh pr merge 7 --squash --delete-branch")
if denied "$out"; then pass; else
  fail "a plain gh pr merge was allowed in a repo that carries the pinned merge tool"
fi
# And the refusal has to say what to run instead, or it is a dead end.
if holds "$out" "wait_for_checks.py 7 --merge"; then pass; else
  fail "the refusal does not name the command to use instead: $out"
fi
# claude-config#3252: a redirection glued to a word, and a function's body. The reader split on
# spaces only, so this gate saw a program named gh>/dev/null, or a subcommand named 2>/dev/null or
# pr>/dev/null, and the first command of a function's body as a program named f(), and the merge ran
# past the pinned tool.
for glued in "gh>/dev/null pr merge 7 --squash" "gh pr>/dev/null merge 7 --squash" "gh pr merge>/dev/null 7 --squash" \
             "gh 2>/dev/null pr merge 7 --squash" "f() { gh pr merge 7 --squash; }; f"; do
  if denied "$(run_hook "$dir" "$glued")"; then pass; else
    fail "#3252 a plain merge was allowed in a repo that carries the pinned merge tool: $glued"
  fi
done
if denied "$(run_hook "$dir" "gh pr view>/dev/null 7 --json mergeable")"; then
  fail "#3252 control: a view with a redirection glued on was refused as a merge"; else pass; fi
rm -rf "$dir"

# 2. Green is not enough on its own. This is the whole point: the rollup can
#    read green for a commit that is no longer the head.
dir=$(make_repo with-tool "$GREEN")
if denied "$(run_hook "$dir" "gh pr merge 7 --squash")"; then pass; else
  fail "a green rollup let a plain merge through in a repo with the tool"
fi
rm -rf "$dir"

# 3. The visible override for the one case where the tool cannot be used, under the tool rule's
#    OWN name. It used to share ALLOW_UNPINNED_MERGE with the commit pin, so bypassing the script
#    also dropped the pin and landed on the weakest merge available (#347).
dir=$(make_repo with-tool "$GREEN")
if denied "$(run_hook "$dir" "SKIP_MERGE_TOOL=1 gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; then
  fail "the tool rule's own override did not let a pinned merge through"
else pass; fi
rm -rf "$dir"

# 3b. And skipping the tool does NOT skip the pin. This is the whole of #347: one token switching
#     off two rules meant whoever bypassed the script silently lost a rule they never named.
dir=$(make_repo with-tool "$GREEN")
out=$(run_hook "$dir" "SKIP_MERGE_TOOL=1 gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "skipping the repo tool also skipped the commit pin: $out"
fi
if holds "$out" "--match-head-commit $HEAD_SHA"; then pass; else
  fail "the refusal is not the pin rule's: $out"
fi
rm -rf "$dir"

# 3c. Each override answers only its OWN rule. The pin's override does not get you past the tool.
dir=$(make_repo with-tool "$GREEN")
out=$(run_hook "$dir" "ALLOW_UNPINNED_MERGE=1 gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "the pin's override let a plain merge past the repo tool rule: $out"
fi
if holds "$out" "SKIP_MERGE_TOOL=1"; then pass; else
  fail "the tool refusal does not name its own override: $out"
fi
rm -rf "$dir"

# 3d. Both, for somebody who genuinely means both.
dir=$(make_repo with-tool "$GREEN")
if denied "$(run_hook "$dir" "SKIP_MERGE_TOOL=1 ALLOW_UNPINNED_MERGE=1 gh pr merge 7 --squash")"; then
  fail "naming both overrides did not let the merge through"
else pass; fi
rm -rf "$dir"

# 4. The control: a repo WITHOUT the tool still merges, PINNED to the commit
#    the gate just read. Before #345 this case asserted that a plain merge went
#    through, which is the behaviour that change reverses.
dir=$(make_repo without-tool "$GREEN")
if denied "$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; then
  fail "a green PR pinned to the judged commit was blocked"
else pass; fi
rm -rf "$dir"

# 5. And a red one there is still refused, so the old gate is intact.
dir=$(make_repo without-tool "$RED")
if denied "$(run_hook "$dir" "gh pr merge 7 --squash")"; then pass; else
  fail "a red PR was allowed to merge"
fi
rm -rf "$dir"

# claude-config#5128: bash expands braces in a command's own name before it runs anything, and
# zsh does behind a runner or a modifier, so `{gh,pr} merge 7` is the merge. Read as a program
# named {gh,pr} it was no merge to this gate, and a red pull request merged.
dir=$(make_repo without-tool "$RED")
for named in "bash -c '{gh,pr} merge 7 --squash'" "command {gh,pr} merge 7 --squash" "noglob {gh,pr,merge} 7 --squash" \
             "{gh,pr} merge 7 --squash" "env GH_TOKEN=x {gh,pr} merge 7 --squash" "if true; then command {gh,pr} merge 7; fi" \
             "{command,-p} {gh,pr} merge 7 --squash" "command {-p,gh} pr merge 7 --squash" "env {-i,gh} pr merge 7 --squash" \
             "find . -maxdepth 0 -exec {gh,pr} merge 7 --squash \\;" "script -q /dev/null {gh,pr} merge 7 --squash" \
             "find . -maxdepth 0 -exec {command,-p} {gh,pr} merge 7 --squash \\;" "find . -maxdepth 0 -exec {nohup,nice} {gh,pr} merge 7 --squash \\;" \
             "script -q /dev/null {command,-p} {gh,pr} merge 7 --squash"; do
  out=$(run_hook "$dir" "$named")
  if denied "$out" && says "$out" "not green"; then pass; else
    fail "#5128 a red pull request was allowed to merge behind a name in braces: $named: $out"
  fi
done
named="bash -c '{gh,pr} view 7'"
if denied "$(run_hook "$dir" "$named")"; then
  fail "#5128 control: a view behind a name in braces was refused as a merge"; else pass; fi
rm -rf "$dir"
dir=$(make_repo with-tool "$GREEN")
named="bash -c '{gh,pr} merge 7 --squash'"
if denied "$(run_hook "$dir" "$named")"; then pass; else
  fail "#5128 a plain merge behind a name in braces was allowed in a repo that carries the pinned merge tool"
fi
rm -rf "$dir"

# claude-config#5178: the shells expand braces in every word of a command, so `gh {pr,merge} 7`
# is the merge too, and so is one whose program stands where a runner takes an option's value.
# Read with the braces left in its words it was no merge to this gate, and a red pull request
# merged.
dir=$(make_repo without-tool "$RED")
for worded in "gh {pr,merge} 7 --squash" "gh pr {merge,7} --squash" "gh pr {merge,--squash} 7" \
              "bash -c 'gh {pr,merge} 7 --squash'" "env GH_TOKEN=x gh {pr,merge} 7 --squash" "if true; then gh {pr,merge} 7; fi" \
              "nice -n {5,gh} pr merge 7 --squash" "{nice,-n} {5,gh} pr merge 7 --squash" "env -u {X,gh} pr merge 7 --squash" \
              "find . -maxdepth 0 {-exec,gh} pr merge 7 --squash \\;" "find . -maxdepth 0 -exec gh {pr,merge} 7 --squash \\;" \
              "script {-q,/dev/null,gh} pr merge 7 --squash" "A=\$[\$(echo 1)] gh {pr,merge} 7 --squash" \
              "gh pr {mer,--subject=x}ge 7 --squash" "gh pr mer{ge,ge} 7 --squash" "bash -c 'gh pr {mer,--subject=x}ge 7 --squash'"; do
  out=$(run_hook "$dir" "$worded")
  if denied "$out" && says "$out" "not green"; then pass; else
    fail "#5178 a red pull request was allowed to merge with braces among the command's words: $worded: $out"
  fi
done
# Where the braces stand behind the word merge the command as typed is a merge already, and the
# one written out is a second record of it: the gate refuses the pair, whatever it says of them.
for worded in "gh pr merge {7,--squash}" "gh pr merge 7 {--squash,--delete-branch}"; do
  if denied "$(run_hook "$dir" "$worded")"; then pass; else
    fail "#5178 a red pull request was allowed to merge with braces behind the word merge: $worded"
  fi
done
for worded in "gh {pr,view} 7" "gh pr view {7,--json,state}" "gh pr comment 7 --body '{pr,merge}'"; do
  if denied "$(run_hook "$dir" "$worded")"; then
    fail "#5178 control: a command that merges nothing was refused as a merge: $worded"; else pass; fi
done
rm -rf "$dir"
dir=$(make_repo with-tool "$GREEN")
worded="gh {pr,merge} 7 --squash"
if denied "$(run_hook "$dir" "$worded")"; then pass; else
  fail "#5178 a plain merge with braces among its words was allowed in a repo that carries the pinned merge tool"
fi
rm -rf "$dir"

# 6. Anything that is not a merge is none of this hook's business.
dir=$(make_repo with-tool "$GREEN")
if denied "$(run_hook "$dir" "gh pr view 7")"; then
  fail "the hook blocked a command that was not a merge"
else pass; fi
rm -rf "$dir"


# 6. The second pinned tool: a repo whose merge goes through its own shell
#    wrapper is held to the same rule, and the refusal names ITS command.
#    Without this, adding a tool to the table would be untested and the rule
#    would silently apply to one repo only.
dir=$(make_repo with-npm-tool "$GREEN")
out=$(run_hook "$dir" "gh pr merge 7 --squash --delete-branch")
if denied "$out"; then pass; else
  fail "a plain gh pr merge was allowed in a repo that carries a shell merge wrapper"
fi
if holds "$out" "npm run merge -- 7"; then pass; else
  fail "the refusal does not name the wrapper's own command: $out"
fi
# It must name the tool it found, not the other repo's, or the message sends
# somebody to a file that is not there.
if holds "$out" "wait_for_checks"; then
  fail "the refusal names the other repo's tool: $out"
else pass; fi
rm -rf "$dir"

# 7. The visible override works for the second tool too.
dir=$(make_repo with-npm-tool "$GREEN")
if denied "$(run_hook "$dir" "SKIP_MERGE_TOOL=1 gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; then
  fail "the visible override did not let the merge through for the shell wrapper"
else pass; fi
rm -rf "$dir"

# 8. And a red PR there is still refused by the ORIGINAL gate, reached through
#    the override, so the two rules do not answer for each other (L178).
dir=$(make_repo with-npm-tool "$RED")
if denied "$(run_hook "$dir" "SKIP_MERGE_TOOL=1 gh pr merge 7 --squash")"; then pass; else
  fail "a red PR was allowed through once the pinned-tool rule was overridden"
fi
rm -rf "$dir"

echo "block-red-merge: a directory holding more than one checkout (#346)"

# The gate resolves the directory the merge will run in, and when the session sits above the
# checkout it looks one level down. With TWO checkouts down there it used to take whichever the
# glob yielded first and answer about that repo's pull request #7. Now it refuses, and names them,
# because the generic "gh returned nothing" it would otherwise reach is a true sentence about a
# different fault and sends somebody to look at the wrong thing (L11, L521).
run_hook_above() {  # $1 = the directory ABOVE the checkouts, $2 = command
  printf '{"tool_input":{"command":%s},"cwd":%s}' \
    "$(printf '%s' "$2" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
    "$(printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
    | (cd "$1" && PATH="$1/bin:$PATH" bash "$HOOK")
}
dir=$(make_repo without-tool "$GREEN")
mkdir -p "$dir/other/.git"
out=$(run_hook_above "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then pass; else
  fail "a merge run above two checkouts was allowed, so the gate picked one of them: $out"
fi
if { holds "$out" "$dir/repo" && holds "$out" "$dir/other"; }; then pass; else
  fail "the refusal does not name both checkouts it was torn between: $out"
fi
rm -rf "$dir"

# The control: ONE checkout below the session directory still resolves, or this would have blocked
# every project shaped like PET, which is the shape the walk was written for (L159).
dir=$(make_repo without-tool "$GREEN")
if denied "$(run_hook_above "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; then
  fail "a merge run above a single checkout was blocked"
else pass; fi
rm -rf "$dir"

echo "block-red-merge: the merge is pinned to the commit that was judged (#345)"

# The rollup answers about the pull request, not about a commit, and it is read a moment BEFORE
# the merge runs. A push landing in that gap is merged unjudged, and afterwards it looks exactly
# like a merge that was judged, which is the failure the whole gate exists to prevent (L179).
# Until #345 the only repos protected were the two carrying their own pinned merge tool.
#
# gh pr merge already takes --match-head-commit, and GitHub refuses when the head has moved, so
# the gate requires the flag rather than needing a tool per repo.

# 1. A plain merge of a GREEN pull request is refused for carrying no pin.
dir=$(make_repo without-tool "$GREEN")
out=$(run_hook "$dir" "gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "a green pull request was merged without pinning the commit its checks were read for: $out"
fi
# And the refusal hands over the command to run, or it is a dead end: the person is left
# knowing a flag exists and not which commit to give it (L406, L111).
if holds "$out" "--match-head-commit $HEAD_SHA"; then pass; else
  fail "the refusal does not name the command to run instead: $out"
fi
rm -rf "$dir"

# 2. Pinned to a DIFFERENT commit is worse than unpinned, not better: it hands GitHub a commit
#    nothing judged while reading as the careful route. Distinct cause, distinct message (L11).
dir=$(make_repo without-tool "$GREEN")
other=0000000000000000000000000000000000000000
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $other")
if denied "$out"; then pass; else
  fail "a merge pinned to a commit the gate never judged was allowed: $out"
fi
# It has to name BOTH, or the reader cannot see which of the two is the judged one.
if { holds "$out" "$HEAD_SHA" && holds "$out" "$other"; }; then pass; else
  fail "the refusal does not name both the judged commit and the one the command pinned: $out"
fi
rm -rf "$dir"

# 3. Green, but gh did not say WHICH commit it was green for. The gate cannot pin what it cannot
#    read, and merging unpinned in silence is the thing this rule exists to stop, so it fails
#    closed. Its own message, because "you did not pin it" would send somebody to add a flag whose
#    value nothing here can supply (L11, L109).
dir=$(make_repo without-tool "$GREEN_NO_HEAD")
out=$(run_hook "$dir" "gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "a green rollup with no head commit in it was merged unpinned: $out"
fi
if says "$out" "head commit"; then pass; else
  fail "the refusal does not say the head commit could not be read: $out"
fi
if holds "$out" "--match-head-commit $HEAD_SHA"; then
  fail "it told the person to pin a commit it had just said it could not read: $out"
else pass; fi
rm -rf "$dir"

# 3b. The same fixture with the up to date rule stood down (#770). Since #768 that rule runs first
#     and refuses a missing head commit itself, so case 3 above no longer reaches the pin rule's
#     own refusal. Without this case that refusal could be deleted with the suite still green
#     (L151). Assert a phrase only the pin rule's refusal carries.
dir=$(make_repo without-tool "$GREEN_NO_HEAD")
out=$(run_hook "$dir" "ALLOW_BEHIND_MERGE=1 gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "with the up to date rule stood down, a green rollup with no head commit was merged unpinned: $out"
fi
if says "$out" "cannot be pinned to the commit those checks were actually run for"; then pass; else
  fail "the pin rule's own no head refusal was not the one reached: $out"
fi
if holds "$out" "ALLOW_UNPINNED_MERGE=1"; then pass; else
  fail "the pin rule's no head refusal does not name its own override: $out"
fi
rm -rf "$dir"

# 4. The visible override, under the name already used for exactly this: merging without a commit
#    pin. A second name for one idea is two vocabularies for one rule.
dir=$(make_repo without-tool "$GREEN")
if denied "$(run_hook "$dir" "ALLOW_UNPINNED_MERGE=1 gh pr merge 7 --squash")"; then
  fail "the visible override did not let an unpinned merge through"
else pass; fi
rm -rf "$dir"

# 5. A RED pull request is still refused BY THE GREEN GATE, in its own words. The new rule must not
#    answer for the old one: a red run reported as "you did not pin the commit" sends somebody to
#    add a flag and try again, and the second attempt is the merge this gate was built to stop
#    (L11, L178).
dir=$(make_repo without-tool "$RED")
out=$(run_hook "$dir" "gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "a red pull request was allowed once the pin rule was added"
fi
if says "$out" "not green"; then pass; else
  fail "a red pull request was refused for the wrong reason: $out"
fi
rm -rf "$dir"

# 6. And a repo with no CI at all still merges plain. The pin protects a VERDICT, and there is no
#    verdict here to protect, so requiring it would block every repo without tests for a reason
#    that does not apply to them (L615, L324).
dir=$(make_repo without-tool "$NONE_CLEAN")
if denied "$(run_hook "$dir" "gh pr merge 7 --squash")"; then
  fail "a repo with no CI at all was blocked for not pinning a commit nothing had judged"
else pass; fi
rm -rf "$dir"

echo "block-red-merge: a pull request with no checks at all (#131)"

# A conflicting branch has no merge commit for GitHub to build, so the workflow is never
# SCHEDULED and the rollup comes back empty. That is indistinguishable from a repo with no CI, and
# the gate used to allow both: it would merge a pull request whose tests never ran, which is the
# one thing it exists to prevent (L98).
dir=$(make_repo with-ci "$NONE_CONFLICTING")
out=$(run_hook "$dir" "gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "a conflicting PR with no checks was allowed through: $out"
fi
if says "$out" "conflict"; then pass; else
  fail "the refusal does not say the branch conflicts, which is the one thing that explains it: $out"
fi
if { says "$out" "rebase" || says "$out" "merge the base"; }; then pass; else
  fail "the refusal does not say what to do about it: $out"
fi
rm -rf "$dir"

# The same empty rollup in a repo that HAS a workflow triggered by pull requests. Not a conflict,
# so something else stopped the run: a broken workflow file, Actions turned off, a queue that never
# started. Whatever it is, the tests did not run, and merging on that is merging blind.
dir=$(make_repo with-ci "$NONE_CLEAN")
out=$(run_hook "$dir" "gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "a PR with no checks was allowed in a repo whose workflows run on pull requests: $out"
fi
if says "$out" "conflict"; then
  fail "it blamed a conflict when the branch merges cleanly: $out"
else pass; fi
rm -rf "$dir"

# And the case the old behaviour was written for, which must keep working: a repo with no CI at
# all has nothing that could be red, so an empty rollup is the honest answer and the merge goes
# through. Without this the fix above would just block every merge in every repo without tests.
dir=$(make_repo without-tool "$NONE_CLEAN")
if denied "$(run_hook "$dir" "gh pr merge 7 --squash")"; then
  fail "a repo with no CI at all was blocked for having no checks"
else pass; fi
rm -rf "$dir"

# A repo whose only workflow does not run on pull requests is the same case: nothing was ever
# going to check this PR, so an empty rollup is expected rather than suspicious.
dir=$(make_repo with-ci-not-on-prs "$NONE_CLEAN")
if denied "$(run_hook "$dir" "gh pr merge 7 --squash")"; then
  fail "a repo whose workflows never run on pull requests was blocked: it has no PR checks to wait for"
else pass; fi
rm -rf "$dir"

# GitHub answers UNKNOWN while it is still working out whether the branch merges. That is not
# evidence of a conflict, and it is not evidence of a clean branch either, so it must not be
# treated as either: the workflow question below still decides (L11).
dir=$(make_repo with-ci "$NONE_UNKNOWN")
out=$(run_hook "$dir" "gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "an unknown mergeable state with no checks was allowed through: $out"
fi
if says "$out" "conflict"; then
  fail "it asserted a conflict GitHub had not confirmed: $out"
else pass; fi
rm -rf "$dir"

# The visible override still works here, or a genuine case with no other route becomes unmergeable.
# It lifts the rules about the checks and no other (claude-config#4867), so the merge it lets
# through is one that pins the head, and the same merge unpinned is refused by the pin.
dir=$(make_repo with-ci "$(printf '%s' "$NONE_CONFLICTING" | jq -c --arg sha "$HEAD_SHA" '. + {headRefName: "feat/x", headRefOid: $sha}')")
if denied "$(run_hook "$dir" "ALLOW_RED_MERGE=1 gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; then
  fail "the visible override did not let a pinned no-checks merge through"
else pass; fi
out=$(run_hook "$dir" "ALLOW_RED_MERGE=1 gh pr merge 7 --squash")
if denied "$out" && holds "$out" "ALLOW_UNPINNED_MERGE=1"; then pass; else
  fail "#4867 the checks override let a no-checks merge through unpinned, and the pin has a word of its own: $out"
fi
rm -rf "$dir"

echo "block-red-merge: repos the active gh account cannot see (nursedex, 2026-08-30)"

# A REAL git repo with a GitHub remote, so the hook has an identity to check the
# answer against. The repos above deliberately have none, which is why they
# exercise the no-remote path and why this needs its own builder.
#
# The fake gh is written by a plain heredoc, never one inside $(...): macOS
# ships bash 3.2, which mis-parses that and the whole suite fails to parse.
make_remote_repo() {  # $1 = owner/name ; $2 = which fake gh
  local dir; dir=$(mktemp -d)
  mkdir -p "$dir/repo" "$dir/bin"
  ( cd "$dir/repo" && git init -q && git remote add origin "https://github.com/$1.git" )

  # The real situation: the ACTIVE account answers 404 on this repo and returns
  # nothing, while a second logged-in account can see it. The hook read that
  # empty answer, could not tell it from a pull request that does not exist,
  # and refused every merge in the repo.
  #
  # The word "answers" is doing real work there. The #145 scan reads a run of
  # digits followed immediately by an s as a duration, which is how it catches a
  # stale timing left in a comment, and it cannot tell that spelling from a
  # status code written the same way. The prose moved rather than the rule:
  # loosening the rule would exempt every genuine duration too, and a guard that
  # is green on the sentence explaining it is no guard at all (L103).
  if [ "$2" = "second-account-green" ]; then
    cat > "$dir/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_CALL_LOG"
case "$*" in
  *"/compare/"*)
    printf '%s\n' "$*" >> "${GH_COMPARE_LOG:-/dev/null}"
    if [ -n "${GH_COMPARE_FAIL:-}" ]; then echo "gh: Server Error (HTTP 500)" >&2; exit 1; fi
    if [ -n "${GH_COMPARE_TOKEN:-}" ] && [ "${GH_TOKEN:-}" != "$GH_COMPARE_TOKEN" ]; then
      echo "gh: Not Found (HTTP 404)" >&2; exit 1
    fi
    if [ -n "${GH_COMPARE_JSON:-}" ]; then printf '%s\n' "$GH_COMPARE_JSON"
    else printf '%s\n' '{"status":"ahead","ahead_by":1,"behind_by":0}'; fi
    ;;
  *"/actions/runs"*) printf '%s\n' '{"total_count":0,"workflow_runs":[]}' ;;
  *"auth status"*)
    printf 'Logged in to github.com account danwright32 (keyring)\n'
    printf 'Logged in to github.com account nursedexapp (keyring)\n'
    ;;
  *"auth token -u nursedexapp"*) printf 'tok-nursedexapp\n' ;;
  *"auth token -u "*) printf 'tok-other\n' ;;
  *"pr view"*)
    if [ "${GH_TOKEN:-}" = "tok-nursedexapp" ]; then
      printf '%s\n' '{"number":7,"baseRefName":"main","statusCheckRollup":[{"name":"tests","conclusion":"SUCCESS"}],"headRefOid":"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678","url":"https://github.com/acme/widget/pull/7"}'
    fi
    ;;
esac
SH
  fi

  if [ "$2" = "second-account-red" ]; then
    cat > "$dir/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_CALL_LOG"
case "$*" in
  *"/compare/"*)
    printf '%s\n' "$*" >> "${GH_COMPARE_LOG:-/dev/null}"
    if [ -n "${GH_COMPARE_FAIL:-}" ]; then echo "gh: Server Error (HTTP 500)" >&2; exit 1; fi
    if [ -n "${GH_COMPARE_TOKEN:-}" ] && [ "${GH_TOKEN:-}" != "$GH_COMPARE_TOKEN" ]; then
      echo "gh: Not Found (HTTP 404)" >&2; exit 1
    fi
    if [ -n "${GH_COMPARE_JSON:-}" ]; then printf '%s\n' "$GH_COMPARE_JSON"
    else printf '%s\n' '{"status":"ahead","ahead_by":1,"behind_by":0}'; fi
    ;;
  *"/actions/runs"*) printf '%s\n' '{"total_count":0,"workflow_runs":[]}' ;;
  *"auth status"*) printf 'Logged in to github.com account nursedexapp (keyring)\n' ;;
  *"auth token -u "*) printf 'tok-nursedexapp\n' ;;
  *"pr view"*)
    if [ "${GH_TOKEN:-}" = "tok-nursedexapp" ]; then
      printf '%s\n' '{"number":7,"baseRefName":"main","statusCheckRollup":[{"name":"tests","conclusion":"FAILURE"}],"headRefOid":"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678","url":"https://github.com/acme/widget/pull/7"}'
    fi
    ;;
esac
SH
  fi

  # Every account answers, but about a DIFFERENT repo.
  if [ "$2" = "wrong-repo" ]; then
    cat > "$dir/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_CALL_LOG"
case "$*" in
  *"/compare/"*)
    printf '%s\n' "$*" >> "${GH_COMPARE_LOG:-/dev/null}"
    if [ -n "${GH_COMPARE_FAIL:-}" ]; then echo "gh: Server Error (HTTP 500)" >&2; exit 1; fi
    if [ -n "${GH_COMPARE_TOKEN:-}" ] && [ "${GH_TOKEN:-}" != "$GH_COMPARE_TOKEN" ]; then
      echo "gh: Not Found (HTTP 404)" >&2; exit 1
    fi
    if [ -n "${GH_COMPARE_JSON:-}" ]; then printf '%s\n' "$GH_COMPARE_JSON"
    else printf '%s\n' '{"status":"ahead","ahead_by":1,"behind_by":0}'; fi
    ;;
  *"/actions/runs"*) printf '%s\n' '{"total_count":0,"workflow_runs":[]}' ;;
  *"auth status"*) printf 'Logged in to github.com account danwright32 (keyring)\n' ;;
  *"auth token -u "*) printf 'tok\n' ;;
  *"pr view"*)
    printf '%s\n' '{"number":7,"baseRefName":"main","statusCheckRollup":[{"name":"tests","conclusion":"SUCCESS"}],"url":"https://github.com/someone/else/pull/7"}'
    ;;
esac
SH
  fi

  chmod +x "$dir/bin/gh"
  printf '%s' "$dir"
}

dir=$(make_remote_repo acme/widget second-account-green)
GH_CALL_LOG="$dir/gh-calls.log"; export GH_CALL_LOG; : > "$GH_CALL_LOG"
# The up to date comparison (#766) answers only under the account that could see the pull request,
# as the real repository would, so this case also proves that question is asked as that account.
out=$(GH_COMPARE_TOKEN=tok-nursedexapp run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then
  fail "a green pull request was blocked because the ACTIVE account cannot see the repo: $out"
else pass; fi

# Dan runs concurrent sessions under different accounts. Switching the shared
# keyring's active account to read one repo would break whatever else is using
# it, so the token is scoped per call and the active account is never touched.
if grep -q "auth switch" "$GH_CALL_LOG"; then
  fail "the hook ran gh auth switch, which changes the shared active account"
else pass; fi

# The fallback has to have actually been taken, or a fake that answered on the
# first call would pass this identically and prove nothing (L159).
if grep -q "auth token -u" "$GH_CALL_LOG"; then pass; else
  fail "the hook never asked for a scoped token, so the fallback was not exercised"
fi
rm -rf "$dir"

# Reaching the answer by a new route must not change how the answer is READ.
dir=$(make_remote_repo acme/widget second-account-red)
GH_CALL_LOG="$dir/gh-calls.log"; export GH_CALL_LOG; : > "$GH_CALL_LOG"
if denied "$(run_hook "$dir" "gh pr merge 7 --squash")"; then pass; else
  fail "a FAILING check reached through the scoped-token fallback was allowed to merge"
fi
rm -rf "$dir"

# New strictness. An answer about ANOTHER repo used to be read as this pull
# request's verdict, and verifying one pull request's checks while merging a
# different one is the exact mistake this gate exists to stop.
dir=$(make_remote_repo acme/widget wrong-repo)
GH_CALL_LOG="$dir/gh-calls.log"; export GH_CALL_LOG; : > "$GH_CALL_LOG"
out=$(run_hook "$dir" "gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "a green rollup about a DIFFERENT repo was accepted as this pull request's verdict"
fi
# Distinct causes get distinct messages: this must not read like "gh said nothing" (L11).
# `case`, not a pipeline into grep -q: a short circuiting consumer can kill the
# producer and report a failure that never happened (L183).
case "$out" in
  *someone/else*) pass ;;
  *) fail "the refusal does not name the repo it was actually told about: $out" ;;
esac
rm -rf "$dir"
unset GH_CALL_LOG

echo "block-red-merge: each check is judged by its NEWEST run on the head commit (#382)"

# The rollup lists EVERY run of a check on the head commit, not only the latest. On ovation PR 312
# "Closing keywords GitHub reads" failed on the original description and passed once it was edited,
# both on one head, and the gate refused the merge as not green, so the only way through was a new
# commit. A superseded run is not the verdict on that commit (L179).
#
# The shape is the real one: gh reports __typename, workflowName, name, status, conclusion and
# startedAt on a check run. Each pair below is written in BOTH orders, because on real pull requests
# (ovation 305, 310, 311, read 2026-09-17) the array put the newer run first as often as last, so a
# gate reading position would pass one order and fail the other.
#
# A refusal alone proves nothing here: a fixture gh cannot parse is refused too, as "gh returned
# nothing", which happened twice while these were written (L140). So each red case asserts the
# refusal is the green gate's own.
refused_red() { denied "$1" && holds "$1" "is not green: "; }
T1='2026-09-14T17:20:00Z'
T2='2026-09-14T17:28:36Z'
run_json() {  # $1 = workflow, $2 = name, $3 = status, $4 = conclusion, $5 = startedAt
  printf '{"__typename":"CheckRun","workflowName":"%s","name":"%s","status":"%s","conclusion":"%s","startedAt":"%s"}' \
    "$1" "$2" "$3" "$4" "$5"
}
rollup_of() {  # the runs, as arguments ; prints a rollup for PR 7 at HEAD_SHA
  local IFS=,
  printf '{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[%s],"headRefOid":"%s"}' "$*" "$HEAD_SHA"
}
SUITE_GREEN=$(run_json CI suite COMPLETED SUCCESS "$T1")
KW_OLD_FAIL=$(run_json "Pull request description" "Closing keywords GitHub reads" COMPLETED FAILURE "$T1")
KW_NEW_PASS=$(run_json "Pull request description" "Closing keywords GitHub reads" COMPLETED SUCCESS "$T2")
KW_OLD_PASS=$(run_json "Pull request description" "Closing keywords GitHub reads" COMPLETED SUCCESS "$T1")
KW_NEW_FAIL=$(run_json "Pull request description" "Closing keywords GitHub reads" COMPLETED FAILURE "$T2")

# 1. A failed run superseded by a pass on the same head is green, whichever order gh lists them in.
for order in "$KW_OLD_FAIL,$KW_NEW_PASS" "$KW_NEW_PASS,$KW_OLD_FAIL"; do
  dir=$(make_repo without-tool "$(rollup_of "$SUITE_GREEN" "$order")")
  out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
  if denied "$out"; then
    fail "a failed run superseded by a passing run of the same check was counted against the merge: $out"
  else pass; fi
  rm -rf "$dir"
done

# 2. The positive control in the same shape: a pass superseded by a FAILURE is red, in both orders,
#    and in the green gate's own words. Without this, the case above is satisfied by a gate that
#    stopped reading failures at all (L159).
for order in "$KW_OLD_PASS,$KW_NEW_FAIL" "$KW_NEW_FAIL,$KW_OLD_PASS"; do
  dir=$(make_repo without-tool "$(rollup_of "$SUITE_GREEN" "$order")")
  out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
  if refused_red "$out"; then pass; else
    fail "a check whose NEWEST run failed was allowed because an older run had passed: $out"
  fi
  if holds "$out" "Closing keywords GitHub reads=FAILURE"; then pass; else
    fail "the refusal does not name the check whose newest run failed: $out"
  fi
  rm -rf "$dir"
done

# 3. The newest run still going is not green, even over an older pass. It has a start time, so it
#    sorts newest.
dir=$(make_repo without-tool "$(rollup_of "$SUITE_GREEN" "$KW_OLD_PASS" \
  "$(run_json "Pull request description" "Closing keywords GitHub reads" IN_PROGRESS "" "$T2")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out"; then pass; else
  fail "a check whose newest run is still in progress was read as green from an older pass: $out"
fi
if holds "$out" "Closing keywords GitHub reads=PENDING"; then pass; else
  fail "the refusal does not say the newest run is pending: $out"
fi
rm -rf "$dir"

# 4. A QUEUED run has not started, and gh writes its missing start time as the zero time, which
#    sorts OLDEST. Ordered naively, the older pass would answer for a run nobody has seen finish.
dir=$(make_repo without-tool "$(rollup_of "$SUITE_GREEN" "$KW_OLD_PASS" \
  "$(run_json "Pull request description" "Closing keywords GitHub reads" QUEUED "" "0001-01-01T00:00:00Z")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out"; then pass; else
  fail "a queued rerun with no start time was outranked by an older pass: $out"
fi
rm -rf "$dir"

# 5. Two workflows can each carry a job of the same name. Those are two checks, not two runs of one,
#    so a newer pass in one workflow must not answer for a failure in the other.
dir=$(make_repo without-tool "$(rollup_of \
  "$(run_json lint test COMPLETED FAILURE "$T1")" "$(run_json unit test COMPLETED SUCCESS "$T2")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out"; then pass; else
  fail "a failing job was hidden by a newer job of the same name in a DIFFERENT workflow: $out"
fi
rm -rf "$dir"

# 6. Runs that cannot be put in order say nothing about which is newest, so every run counts, as it
#    did before. A superseding pass nobody can date is not allowed to clear a failure.
dir=$(make_repo without-tool "$(rollup_of \
  '{"name":"tests","conclusion":"FAILURE"}' '{"name":"tests","conclusion":"SUCCESS"}')")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out"; then pass; else
  fail "an undated pass was taken as superseding an undated failure: $out"
fi
rm -rf "$dir"
#    And where only SOME runs are dated. Picking the newest of the dated ones would hide the undated
#    failure, which is the case the rule above exists for: when both are undated, taking every run
#    tied on "no date" happens to give the same answer, so that pair alone could not see it removed.
dated_pass=$(printf '{"name":"tests","conclusion":"SUCCESS","startedAt":"%s"}' "$T2")
dir=$(make_repo without-tool "$(rollup_of '{"name":"tests","conclusion":"FAILURE"}' "$dated_pass")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out"; then pass; else
  fail "a dated pass was taken as superseding a failure nobody could date: $out"
fi
# Refused by the GREEN gate, not by a fixture gh could not parse, which is also a refusal (L140).
if holds "$out" "tests=FAILURE"; then pass; else
  fail "the undated failure was not the reason for the refusal: $out"
fi
rm -rf "$dir"

#    The zero time is gh's spelling of "no start time", so it is undated too, not the oldest date
#    there is. A finished failure carrying it must not be outranked by a dated pass.
zero_fail=$(run_json CI suite COMPLETED FAILURE "0001-01-01T00:00:00Z")
dir=$(make_repo without-tool "$(rollup_of "$zero_fail" "$(run_json CI suite COMPLETED SUCCESS "$T2")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out"; then pass; else
  fail "a failure whose start time was gh's zero time was treated as the oldest run: $out"
fi
rm -rf "$dir"

#    Two runs started in the same second cannot be told apart by their start, so both count, in
#    both orders, and a failure is never hidden behind a pass that merely sorted after it.
for order in "$(run_json CI suite COMPLETED FAILURE "$T2"),$(run_json CI suite COMPLETED SUCCESS "$T2")" \
             "$(run_json CI suite COMPLETED SUCCESS "$T2"),$(run_json CI suite COMPLETED FAILURE "$T2")"; do
  dir=$(make_repo without-tool "$(rollup_of "$order")")
  out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
  if refused_red "$out"; then pass; else
    fail "a failure started in the same second as a pass was hidden by it: $out"
  fi
  rm -rf "$dir"
done

# 6b. A run still going counts whenever it started. One that started BEFORE a pass finished is not
#     superseded by it (two events can each start a run of one check on one head, and the newest
#     start is not proof the older run will pass), so the check stays pending until it ends.
dir=$(make_repo without-tool "$(rollup_of \
  "$(run_json CI suite IN_PROGRESS "" "$T1")" "$(run_json CI suite COMPLETED SUCCESS "$T2")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out"; then pass; else
  fail "a run still in progress was hidden by a pass that started after it: $out"
fi
rm -rf "$dir"

# 7. A commit status (the older API) carries context and state, and gh dates it too. Its newest
#    report is the verdict in the same way.
#    The runs are built in variables first: escaped quotes inside a command substitution nested in
#    another one are parsed differently by different bash versions, and the fixture arrived as JSON
#    that would not parse, which the gate correctly refused for a reason unrelated to this case.
legacy_old=$(printf '{"__typename":"StatusContext","context":"ci/legacy","state":"FAILURE","startedAt":"%s"}' "$T1")
legacy_new=$(printf '{"__typename":"StatusContext","context":"ci/legacy","state":"SUCCESS","startedAt":"%s"}' "$T2")
dir=$(make_repo without-tool "$(rollup_of "$legacy_old" "$legacy_new")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then
  fail "a commit status whose newest report passed was refused on an older one: $out"
else pass; fi
rm -rf "$dir"

echo "block-red-merge: a workflow that skipped every job tested nothing (claude-config#5018)"

# GitHub lists a job its own condition skipped as SKIPPED and counts it as passing, a required check
# included. That is right for one job of a workflow whose other jobs ran. A workflow that skipped
# every job ran nothing on the head, so reading it as green merges a tree nothing tested. The shape
# is the one GitHub answers: a skipped job is COMPLETED and SKIPPED with a start time, and a skipped
# matrix job is listed under its unexpanded name.
refused_skipped() { denied "$1" && holds "$1" "is not green: " && holds "$1" "skipped every job"; }
PART_RAW='suites part ${{ matrix.part }}'
SK_DEAL=$(run_json tests deal COMPLETED SKIPPED "$T1")
SK_PARTS=$(run_json tests "$PART_RAW" COMPLETED SKIPPED "$T1")
SK_SUITE=$(run_json tests suite COMPLETED SKIPPED "$T1")
OTHER_GREEN=$(run_json "account limits app" app COMPLETED SUCCESS "$T1")

# 1. The head's only workflow skipped every job: refused, naming the workflow and its jobs.
dir=$(make_repo without-tool "$(rollup_of "$SK_DEAL" "$SK_PARTS" "$SK_SUITE")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_skipped "$out"; then pass; else
  fail "#5018 a pull request whose only workflow skipped every job was let through as green: $out"; fi
if holds "$out" "tests skipped every job" && holds "$out" "deal" && holds "$out" "suite"; then pass; else
  fail "#5018 the refusal does not name the workflow that ran nothing and its jobs: $out"; fi
if holds "$out" "ALLOW_RED_MERGE=1"; then pass; else
  fail "#5018 the refusal does not name the word that lifts a rule about the checks: $out"; fi
rm -rf "$dir"

# 2. Another workflow's green check does not answer for it, in either order of the list.
for order in "$OTHER_GREEN,$SK_DEAL,$SK_PARTS,$SK_SUITE" "$SK_SUITE,$SK_PARTS,$SK_DEAL,$OTHER_GREEN"; do
  dir=$(make_repo without-tool "$(rollup_of "$order")")
  out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
  if refused_skipped "$out"; then pass; else
    fail "#5018 a workflow that skipped every job was let through beside another workflow's green check: $out"; fi
  if holds "$out" "account limits app skipped"; then
    fail "#5018 the workflow that ran was named as one that skipped every job: $out"; else pass; fi
  rm -rf "$dir"
done

# 3. Control: a workflow with jobs that ran and jobs that were skipped is green, as it was. The
#    list is the shape of claude-config #5040's.
dir=$(make_repo without-tool "$(rollup_of \
  "$(run_json tests suite COMPLETED SUCCESS "$T1")" \
  "$(run_json "suites at a shifted clock" "the shift on the runner, a year ahead" COMPLETED SUCCESS "$T1")" \
  "$(run_json "suites at a shifted clock" "the shift on the runner, a day behind" COMPLETED SUCCESS "$T1")" \
  "$(run_json "suites at a shifted clock" deal COMPLETED SKIPPED "$T1")" \
  "$(run_json "suites at a shifted clock" 'suites part ${{ matrix.part }}, ${{ needs.deal.outputs.name }}' COMPLETED SKIPPED "$T1")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then
  fail "#5018 control: a workflow with skipped jobs beside jobs that ran was refused: $out"; else pass; fi
rm -rf "$dir"

# 4. A later run of the same workflow that ran its jobs and passed is the verdict: the skipped run
#    before it is superseded check by check, and the matrix job's unexpanded name, which no later
#    run reports under, does not hold the workflow back.
dir=$(make_repo without-tool "$(rollup_of "$SK_DEAL" "$SK_PARTS" "$SK_SUITE" \
  "$(run_json tests deal COMPLETED SUCCESS "$T2")" "$(run_json tests "suites part 1" COMPLETED SUCCESS "$T2")" \
  "$(run_json tests suite COMPLETED SUCCESS "$T2")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then
  fail "#5018 a skipped run superseded by a run that passed was still refused: $out"; else pass; fi
rm -rf "$dir"

# 5. The later run still going is not green, in the words the gate has for a check still running.
dir=$(make_repo without-tool "$(rollup_of "$SK_DEAL" "$SK_PARTS" "$SK_SUITE" \
  "$(run_json tests deal IN_PROGRESS "" "$T2")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out" && holds "$out" "deal=PENDING"; then pass; else
  fail "#5018 a skipped run whose later run is still going was not refused as pending: $out"; fi
rm -rf "$dir"

# 6. A later run that failed is red, not a workflow that skipped.
dir=$(make_repo without-tool "$(rollup_of "$SK_DEAL" "$SK_PARTS" "$SK_SUITE" \
  "$(run_json tests deal COMPLETED SUCCESS "$T2")" "$(run_json tests suite COMPLETED FAILURE "$T2")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out" && holds "$out" "suite=FAILURE"; then pass; else
  fail "#5018 a skipped run whose later run failed was not refused on the failure: $out"; fi
rm -rf "$dir"

# 6a. A skipped run's start time does not order it against a run that ran: GitHub can stamp a
#     draft's skipped job after the start of the run that marking it ready began on the same head.
#     So a skipped run never answers for a run of the same check that ran, whichever is stamped
#     later: a pass is the verdict, a failure is the verdict, and one still going is waited on.
#     With no run that ran, the skipped one stands and the workflow ran nothing.
STAMP_RAN='2026-09-14T17:49:01Z'; STAMP_SKIP='2026-09-14T17:49:04Z'
DOC_SKIP=$(run_json "Doc links" "Doc links" COMPLETED SKIPPED "$STAMP_SKIP")
dir=$(make_repo without-tool "$(rollup_of "$DOC_SKIP" "$(run_json "Doc links" "Doc links" COMPLETED SUCCESS "$STAMP_RAN")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then
  fail "#5018 a run that passed was refused on a skipped run of the same check stamped after it: $out"; else pass; fi
rm -rf "$dir"
dir=$(make_repo without-tool "$(rollup_of "$(run_json "Doc links" "Doc links" COMPLETED FAILURE "$STAMP_RAN")" "$DOC_SKIP")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out" && holds "$out" "Doc links=FAILURE"; then pass; else
  fail "#5018 a run that failed was not refused on its failure beside a skipped run stamped after it: $out"; fi
rm -rf "$dir"
dir=$(make_repo without-tool "$(rollup_of "$DOC_SKIP" "$(run_json "Doc links" "Doc links" IN_PROGRESS "" "$STAMP_RAN")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out" && holds "$out" "Doc links=PENDING"; then pass; else
  fail "#5018 a run still going was not waited on beside a skipped run stamped after it: $out"; fi
rm -rf "$dir"
# A run with no date still makes every run of its check count, a skipped one included, so leaving
# skipped runs out never hides a failure that an undated run made count.
dir=$(make_repo without-tool "$(rollup_of "$(run_json "Doc links" "Doc links" COMPLETED FAILURE "$STAMP_RAN")" \
  "$(run_json "Doc links" "Doc links" COMPLETED SUCCESS "$STAMP_SKIP")" "$(run_json "Doc links" "Doc links" COMPLETED SKIPPED "")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out" && holds "$out" "Doc links=FAILURE"; then pass; else
  fail "#5018 an undated skipped run let a later pass hide a failure that every run counted for: $out"; fi
rm -rf "$dir"
dir=$(make_repo without-tool "$(rollup_of "$OTHER_GREEN" "$DOC_SKIP")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_skipped "$out" && holds "$out" "Doc links skipped every job (Doc links)"; then pass; else
  fail "#5018 a skipped run with no run of its check that ran was let through: $out"; fi
rm -rf "$dir"

# 7. Control: a skipped check that belongs to no workflow (another app's, by its details link) is
#    read as it was. Only a workflow's jobs are counted, since only a workflow is known to have had
#    work to run.
dir=$(make_repo without-tool "$(rollup_of "$(run_json tests suite COMPLETED SUCCESS "$T1")" \
  '{"__typename":"CheckRun","workflowName":"","name":"preview","status":"COMPLETED","conclusion":"SKIPPED","startedAt":"2026-09-14T17:20:00Z","detailsUrl":"https://preview.example.com/deployments/41"}')")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then
  fail "#5018 control: a skipped check of no workflow was refused: $out"; else pass; fi
rm -rf "$dir"

# 9. A skipped job GitHub's answer names no workflow for cannot be placed, so the rule cannot tell
#    whether its workflow ran anything. It is refused, naming the checks and what could not be read:
#    a job of an Actions run by its details link, and a check with neither a workflow nor a link.
unplaced_refused() { denied "$1" && holds "$1" "names no workflow for" && holds "$1" "ALLOW_RED_MERGE=1"; }
no_wf() {  # $1 = name, $2 = details link ("" for none) ; a skipped check with no workflow name
  jq -nc --arg n "$1" --arg u "$2" '{__typename:"CheckRun",name:$n,status:"COMPLETED",conclusion:"SKIPPED",startedAt:"2026-09-14T17:20:00Z"}
    + (if $u == "" then {} else {detailsUrl:$u} end)'
}
ACTIONS_JOB="https://github.com/acme/widget/actions/runs/61/job/1"
dir=$(make_repo without-tool "$(rollup_of "$(no_wf deal "$ACTIONS_JOB")" "$(no_wf suite "$ACTIONS_JOB")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if unplaced_refused "$out" && holds "$out" "deal, suite"; then pass; else
  fail "#5018 skipped Actions jobs with no workflow name were let through, or the refusal does not name them: $out"; fi
rm -rf "$dir"
dir=$(make_repo without-tool "$(rollup_of "$OTHER_GREEN" "$(no_wf suite "$ACTIONS_JOB")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if unplaced_refused "$out"; then pass; else
  fail "#5018 a skipped Actions job with no workflow name was let through beside another workflow's green check: $out"; fi
rm -rf "$dir"
dir=$(make_repo without-tool "$(rollup_of "$OTHER_GREEN" "$(no_wf mystery "")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if unplaced_refused "$out" && holds "$out" "mystery"; then pass; else
  fail "#5018 a skipped check with no workflow name and no details link was let through: $out"; fi
rm -rf "$dir"
dir=$(make_repo without-tool "$(rollup_of "$(no_wf suite "$ACTIONS_JOB")" | jq -c '. + {headRefName: "feat/x"}')")
if denied "$(run_hook "$dir" "ALLOW_RED_MERGE=1 gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; then
  fail "#5018 the checks' override did not lift the refusal of a skipped job that could not be placed"; else pass; fi
rm -rf "$dir"

# 10. The rule itself, handed what is not a list of verdicts: an error, never an answer of none,
#     and a caller that cannot tell which refuses. Read from the copy this suite's gate runs.
said_rc() { ( . "$(dirname "$HOOK")/lib/merge-read.sh" >/dev/null 2>&1; printf '%s' "$1" | mt_skipped_said >/dev/null 2>&1; echo $? ); }
for bad in '' 'null' '{}' '[] []' 'not json'; do
  if [ "$(said_rc "$bad")" = 0 ]; then
    fail "#5018 mt_skipped_said answered none for [$bad], which is not a list of verdicts"; else pass; fi
done
if [ "$(said_rc '[]')" = 0 ]; then pass; else
  fail "#5018 control: mt_skipped_said did not answer for an empty list of verdicts"; fi
if [ "$(said_rc '[{"name":"deal","result":"SKIPPED","url":"","workflow":""}]')" = 3 ]; then pass; else
  fail "#5018 mt_skipped_said did not return 3 for a skipped check it cannot place"; fi

# 11. A rule about the checks, so the checks' own word lifts it, for a merge that pins its head.
dir=$(make_repo without-tool "$(rollup_of "$SK_DEAL" "$SK_PARTS" "$SK_SUITE" | jq -c '. + {headRefName: "feat/x"}')")
if denied "$(run_hook "$dir" "ALLOW_RED_MERGE=1 gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; then
  fail "#5018 the checks' override did not lift the rule about a workflow that skipped every job"; else pass; fi
rm -rf "$dir"

echo "block-red-merge: the pin goes on the gh invocation, not after a pipe (#382)"

# The refusal used to build its suggestion as the whole command plus the flag, so a piped merge came
# back as `... 2>&1 | cat --match-head-commit <sha>`. Run as printed, the flag went to cat, the merge
# was not pinned, and the gate's own reading of the pin accepted it, so nothing said so.
reason_of() {  # $1 = hook output ; prints the refusal text with JSON escaping undone
  printf '%s' "$1" | jq -r '.hookSpecificOutput.permissionDecisionReason // ""' 2>/dev/null
}
dir=$(make_repo without-tool "$GREEN")
while IFS= read -r line; do
  [ -n "$line" ] || continue
  given="${line%% => *}"
  expected="${line#* => }"
  expected="${expected//SHA/$HEAD_SHA}"
  out=$(reason_of "$(run_hook "$dir" "$given")")
  if holds "$out" "Run: $expected . "; then pass; else
    fail "the pinned suggestion for [$given] is not [$expected]: $out"
  fi
done <<'CASES'
gh pr merge 7 --squash --delete-branch 2>&1 | cat => gh pr merge 7 --squash --delete-branch --match-head-commit SHA 2>&1 | cat
gh pr merge 7 --squash && echo merged => gh pr merge 7 --squash --match-head-commit SHA && echo merged
gh pr merge 7 --squash; echo done => gh pr merge 7 --squash --match-head-commit SHA; echo done
echo start && gh pr merge 7 --squash | tail -1 => echo start && gh pr merge 7 --squash --match-head-commit SHA | tail -1
gh pr merge 7 --squash => gh pr merge 7 --squash --match-head-commit SHA
gh pr merge 7 --squash --body "a | b; c" | cat => gh pr merge 7 --squash --body "a | b; c" --match-head-commit SHA | cat
env GH_TOKEN=x gh pr merge 7 --squash | cat => env GH_TOKEN=x gh pr merge 7 --squash --match-head-commit SHA | cat
rtk gh pr --squash=true merge 7; echo done => rtk gh pr --squash=true merge 7 --match-head-commit SHA; echo done
sudo gh --squash=true pr merge 7 2>&1 | tail -1 => sudo gh --squash=true pr merge 7 --match-head-commit SHA 2>&1 | tail -1
CASES

# And the suggestion's own mistake is refused when somebody runs it: a pin after the pipe is handed
# to cat, so the merge is unpinned, and the gate reading the flag anywhere in the line is what let
# that through in silence. The pin counts only on the gh invocation itself.
out=$(run_hook "$dir" "gh pr merge 7 --squash 2>&1 | cat --match-head-commit $HEAD_SHA")
if denied "$out"; then pass; else
  fail "a pin handed to the command after the pipe was accepted as pinning the merge: $out"
fi
out=$(run_hook "$dir" "gh pr merge 7 --squash && echo --match-head-commit $HEAD_SHA")
if denied "$out"; then pass; else
  fail "a pin written into a later command was accepted as pinning the merge: $out"
fi
# The control: the same pipe with the pin where it belongs still merges (L159).
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA 2>&1 | cat")
if denied "$out"; then
  fail "a piped merge pinned on the gh invocation was refused: $out"
else pass; fi
rm -rf "$dir"

# A command that merely TALKS about merging is not a merge. This gate is a PreToolUse
# DENY, so a false positive refuses the WHOLE command and nothing in it runs: on
# 2026-09-10 a heredoc writing an issue body about merge tooling was refused with a
# message about pinning a commit that no command was trying to merge, and the file the
# next step expected was simply not there (claude-config#349).
#
# lib/merge-target.sh has the matcher's own cases. These are here because a correct
# predicate is worth nothing until the gate actually CALLS it (L3).
#
# Assembled from $MERGE rather than written out, so the payload of the command that
# WRITES this file does not itself trip the gate.
MERGE_CMD="gh pr me""rge"
dir=$(make_repo without-tool "$RED")
note="cat > docs/merge-notes.md <<'EOF'
The gate resolves the number; then $MERGE_CMD 7 --squash is what runs
EOF"
out=$(run_hook "$dir" "$note")
if denied "$out"; then fail "a heredoc about merging was refused as a merge: $out"; else pass; fi
out=$(run_hook "$dir" "gh issue comment 5 --body \"then run $MERGE_CMD\"")
if denied "$out"; then fail "an issue comment about merging was refused as a merge: $out"; else pass; fi
# The positive control in the SAME fixture: without it, the two above are satisfied by a
# gate that has stopped refusing anything at all (L159). This rollup is RED, so a real
# merge here must be denied.
out=$(run_hook "$dir" "$MERGE_CMD 7 --squash")
if denied "$out"; then pass; else fail "a red pull request merged, so the cases above prove nothing: $out"; fi
# But a merge in a SUBSTITUTION in the body of a heredoc whose end marker is unquoted is run by the
# shell, so it is a merge and is judged (claude-config#2053); the quoted note above is the control.
out=$(run_hook "$dir" "cat > docs/merge-notes.md <<EOF
merged: \$($MERGE_CMD 7 --squash)
EOF")
if denied "$out"; then pass; else fail "#2053 a red merge in an unquoted heredoc body's substitution was not judged: $out"; fi
out=$(run_hook "$dir" "cat > docs/merge-notes.md <<'EOF'
merged: \$($MERGE_CMD 7 --squash)
EOF")
if denied "$out"; then fail "#2053 a merge in a quoted heredoc body, which is text, was refused: $out"; else pass; fi
rm -rf "$dir"

# And the wrapper stays OUT of this gate's question. Where a repo carries its own commit
# pinned tool this gate NAMES that tool as the route to take, so firing on it would refuse
# the very command it had just recommended, which is a refusal nothing can clear (L109).
dir=$(make_repo with-tool "$GREEN")
out=$(run_hook "$dir" "venv/bin/python tools/wait_for_checks.py 7 --merge")
if denied "$out"; then fail "the gate refused PET's own pinned tool: $out"; else pass; fi
rm -rf "$dir"
dir=$(make_repo with-npm-tool "$GREEN")
out=$(run_hook "$dir" "npm run merge -- 7")
if denied "$out"; then fail "the gate refused the merge route it tells people to use: $out"; else pass; fi
rm -rf "$dir"

# The gate must hold NO list of its own. It kept one, testing for each tool's file by
# hand, while lib/merge-target.sh kept a second list for a different question, and the two
# had to agree by hand. That is what claude-config#351 was, so the guard is on the
# duplication rather than on any one tool (L41, L30).
#
# A source scan, because behaviour cannot see this: both copies agreeing is exactly what
# the passing tests looked like right up to the day they stopped.
own_list=$(grep -nE '^[^#]*\[ -f "(tools|\.github|scripts)/' "$(dirname "$HOOK")/block-red-merge.sh" || true)
if [ -n "$own_list" ]; then
  fail "the gate tests for a merge tool's file itself instead of asking the declaration: $own_list"
else pass; fi
# And it really does consult the shared declaration, so the check above is not satisfied by
# a gate that simply stopped looking for tools at all (L98).
if grep -q 'mt_pinned_tool' "$(dirname "$HOOK")/block-red-merge.sh"; then pass; else
  fail "the gate does not read the shared tool declaration"; fi

echo "block-red-merge: the repository the merge names, not the session's folder (#463)"

# Measured 2026-09-19 from a session started in Ovation, merging danwright32/backstage#26 with both
# checks passed: `--repo danwright32/backstage` was refused as "gh pr view returned nothing", and so
# was a cd written after an assignment, because the gate asked gh about the session's own folder,
# which has no pull request 26. A refusal on a green pull request that names the override teaches
# reaching for the override (L36), and "I could not find it" is not "I could not confirm it is
# green" (L11).
#
# The fake gh resolves a repository the way the real one does: --repo or -R first, then the remote
# of the directory it runs in. It answers a pull request only for a repository with a file under
# prs/, and a contents probe only for a path under remote/, with a 404 otherwise.
make_two_repos() {  # prints a fixture dir holding repo/ (acme/widget) and other/ (other/repo)
  local dir; dir=$(mktemp -d)
  mkdir -p "$dir/repo" "$dir/other" "$dir/bin" "$dir/prs" "$dir/remote"
  ( cd "$dir/repo" && git init -q && git remote add origin "https://github.com/acme/widget.git" )
  ( cd "$dir/other" && git init -q && git remote add origin "https://github.com/other/repo.git" )
  cat > "$dir/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_CALL_LOG"
repo="" prev=""
for a in "$@"; do
  case "$prev" in --repo|-R) repo="$a" ;; esac
  case "$a" in --repo=*) repo="${a#--repo=}" ;; esac
  prev="$a"
done
[ -n "$repo" ] || repo=$(git config --get remote.origin.url 2>/dev/null | sed -E 's#^https://github.com/##; s#[.]git$##')
case "$*" in
  *"/compare/"*)
    printf '%s\n' "$*" >> "${GH_COMPARE_LOG:-/dev/null}"
    if [ -n "${GH_COMPARE_FAIL:-}" ]; then echo "gh: Server Error (HTTP 500)" >&2; exit 1; fi
    if [ -n "${GH_COMPARE_TOKEN:-}" ] && [ "${GH_TOKEN:-}" != "$GH_COMPARE_TOKEN" ]; then
      echo "gh: Not Found (HTTP 404)" >&2; exit 1
    fi
    if [ -n "${GH_COMPARE_JSON:-}" ]; then printf '%s\n' "$GH_COMPARE_JSON"
    else printf '%s\n' '{"status":"ahead","ahead_by":1,"behind_by":0}'; fi
    ;;
  *"/actions/runs"*) printf '%s\n' '{"total_count":0,"workflow_runs":[]}' ;;
  *"auth status"*) printf 'Logged in to github.com account danwright32 (keyring)\n' ;;
  *"auth token -u "*) printf 'tok\n' ;;
  *"pr view"*)
    if [ -n "${GH_OFFLINE:-}" ]; then echo "error connecting to api.github.com" >&2; exit 1; fi
    f="$FIXTURE/prs/$(printf '%s' "$repo" | tr / _)"
    if [ -f "$f" ]; then cat "$f"; exit 0; fi
    echo "GraphQL: Could not resolve to a PullRequest with the number of 7. (repository.pullRequest)" >&2
    exit 1 ;;
  # Which pull request a GraphQL merge's node is (claude-config#1181): GH_NODE_JSON, else GitHub's
  # own answer for a node it cannot resolve.
  "api graphql"*)
    printf '%s\n' "$*" >> "${GH_NODE_LOG:-/dev/null}"
    if [ -n "${GH_NODE_FAIL:-}" ]; then printf '%s\n' "$GH_NODE_FAIL" >&2; exit 1; fi
    if [ -n "${GH_NODE_JSON:-}" ]; then printf '%s\n' "$GH_NODE_JSON"; exit 0; fi
    echo "gh: Could not resolve to a node with the global id of 'PR_x'" >&2; exit 1 ;;
  "api "*)
    if [ -n "${GH_API_BROKEN:-}" ]; then echo "gh: Server Error (HTTP 500)" >&2; exit 1; fi
    # GH_API_FAILS: a file of errors, one spent per probe, so a probe can fail some number of times
    # and then answer (#1096).
    if [ -n "${GH_API_FAILS:-}" ] && [ -s "$GH_API_FAILS" ]; then
      head -1 "$GH_API_FAILS" >&2; tail -n +2 "$GH_API_FAILS" > "$GH_API_FAILS.t"; mv "$GH_API_FAILS.t" "$GH_API_FAILS"; exit 1
    fi
    for a in "$@"; do
      case "$a" in repos/*)
        if [ -e "$FIXTURE/remote/$a" ]; then echo '{}'; exit 0; fi
        echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
      esac
    done
    exit 1 ;;
esac
SH
  chmod +x "$dir/bin/gh"
  printf '%s' "$dir"
}
pr_json() {  # $1 = owner/name, $2 = SUCCESS | FAILURE | none
  if [ "$2" = none ]; then
    printf '{"number":7,"baseRefName":"main","statusCheckRollup":[],"mergeable":"MERGEABLE","url":"https://github.com/%s/pull/7","headRefOid":"%s"}' "$1" "$HEAD_SHA"
  else
    printf '{"number":7,"baseRefName":"main","statusCheckRollup":[{"name":"tests","conclusion":"%s"}],"url":"https://github.com/%s/pull/7","headRefOid":"%s"}' "$2" "$1" "$HEAD_SHA"
  fi
}
two_repos() {  # $1 = other/repo's verdict ; sets dir, FIXTURE and GH_CALL_LOG
  dir=$(make_two_repos)
  FIXTURE="$dir"; GH_CALL_LOG="$dir/gh-calls.log"; export FIXTURE GH_CALL_LOG; : > "$GH_CALL_LOG"
  pr_json other/repo "$1" > "$dir/prs/other_repo"
}
asked_about() {  # $1 = a literal the gh call log must hold
  case "$(cat "$GH_CALL_LOG")" in *"$1"*) return 0 ;; *) return 1 ;; esac
}
PIN="--squash --match-head-commit $HEAD_SHA"

# #1351: gh reads pr's own -R written before the action as well (lessons review of #1353), so the
# rerun hint reads the method and the delete from the words after it too.
two_repos SUCCESS
out=$(GH_COMPARE_JSON='{"status":"diverged","ahead_by":2,"behind_by":3}' run_hook "$dir" "gh pr -R other/repo merge 7 -s -d --match-head-commit $HEAD_SHA")
if denied "$out" && holds "$out" "merge-when-ready.sh 7 --repo other/repo --squash --delete-branch ."; then pass; else fail "#1351 the hint drops the method and delete of a merge with -R before merge: $out"; fi
rm -rf "$dir"

# The issue's own case: --repo naming a repository other than the folder the session sits in.
for form in "--repo other/repo" "-R other/repo" "--repo=other/repo"; do
  two_repos SUCCESS
  out=$(run_hook "$dir" "gh pr merge 7 $form $PIN")
  if denied "$out"; then fail "a green pull request named by [$form] was refused: $out"; else pass; fi
  # And it was allowed because gh was asked about other/repo, not because something else let it by.
  if asked_about "pr view 7 --repo other/repo"; then pass; else
    fail "[$form] did not make the gate ask gh about other/repo: $(cat "$GH_CALL_LOG")"
  fi
  rm -rf "$dir"
done

# Never loosened: a red pull request in the named repository is still refused, in the green gate's
# own words, so the refusal is about its checks and not about failing to find it.
two_repos FAILURE
out=$(run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out" && holds "$out" "is not green: tests=FAILURE"; then pass; else
  fail "a red pull request named by --repo was not refused as red: $out"
fi
rm -rf "$dir"

# claude-config#5128: GH_REPO in front of a runner and a gh named in braces is the repository the
# merge runs in, so the gate asks about that repository's pull request, never the folder's.
named="GH_REPO=other/repo command {gh,pr} merge 7 $PIN"
two_repos FAILURE
out=$(run_hook "$dir" "$named")
if denied "$out" && holds "$out" "is not green: tests=FAILURE"; then pass; else
  fail "#5128 a red pull request named by GH_REPO in front of a gh in braces was not refused as red: $out"
fi
if asked_about "other/repo"; then pass; else
  fail "#5128 GH_REPO in front of a gh in braces did not make the gate ask gh about other/repo: $(cat "$GH_CALL_LOG")"
fi
rm -rf "$dir"
two_repos SUCCESS
out=$(run_hook "$dir" "$named")
if denied "$out"; then fail "#5128 control: a green pull request named by GH_REPO in front of a gh in braces was refused: $out"; else pass; fi
rm -rf "$dir"
# The same behind a runner the braces themselves make.
named="GH_REPO=other/repo {command,-p} {gh,pr} merge 7 $PIN"
two_repos FAILURE
out=$(run_hook "$dir" "$named")
if denied "$out" && holds "$out" "is not green: tests=FAILURE"; then pass; else
  fail "#5128 a red pull request named by GH_REPO in front of a runner and a gh in braces was not refused as red: $out"
fi
if asked_about "other/repo"; then pass; else
  fail "#5128 GH_REPO in front of a runner and a gh in braces did not make the gate ask gh about other/repo: $(cat "$GH_CALL_LOG")"
fi
rm -rf "$dir"
two_repos SUCCESS
out=$(run_hook "$dir" "$named")
if denied "$out"; then fail "#5128 control: a green pull request named by GH_REPO in front of a runner and a gh in braces was refused: $out"; else pass; fi
rm -rf "$dir"
# claude-config#5178: the repository can itself be among the words the braces make, where
# --repo and its value are written in one pair, and so can the pull request's number.
for worded in "gh {--repo,other/repo} pr merge 7 $PIN" "gh pr {merge,7} --repo other/repo $PIN" \
              "gh {pr,merge,7} {--repo,other/repo} $PIN"; do
  two_repos FAILURE
  out=$(run_hook "$dir" "$worded")
  if denied "$out" && holds "$out" "is not green: tests=FAILURE"; then pass; else
    fail "#5178 a red pull request whose repository or number the braces make was not refused as red: $worded: $out"
  fi
  if asked_about "other/repo"; then pass; else
    fail "#5178 a repository the braces make did not make the gate ask gh about other/repo: $worded: $(cat "$GH_CALL_LOG")"
  fi
  rm -rf "$dir"
done
# The command as typed stays a record, so a merge the gate refused for it is refused still: read
# with its braces left in, `gh pr merge 7 {--repo,other/repo}` is a merge in the folder's own
# repository, which holds no pull request 7.
two_repos SUCCESS
for worded in "gh pr merge 7 {--repo,other/repo} $PIN" "gh pr merge {7,--repo,other/repo} $PIN"; do
  out=$(run_hook "$dir" "$worded")
  if denied "$out"; then pass; else fail "#5178 a merge refused for the command as typed was allowed once its braces were written out: $worded"; fi
done
out=$(run_hook "$dir" "gh pr {merge,7} --repo other/repo $PIN")
if denied "$out"; then fail "#5178 control: a green pull request merged by a subcommand the braces make was refused: $out"; else pass; fi
rm -rf "$dir"

# A cd that does not lead the command: after an assignment, and a relative one.
two_repos SUCCESS
out=$(run_hook "$dir" "H=\$(echo 7) ; cd $dir/other && gh pr merge 7 $PIN")
if denied "$out"; then fail "a green merge behind a cd after an assignment was refused: $out"; else pass; fi
out=$(run_hook "$dir" "cd ../other && gh pr merge 7 $PIN")
if denied "$out"; then fail "a green merge behind a relative cd was refused: $out"; else pass; fi
rm -rf "$dir"

# NOT FOUND is its own refusal, naming the repository that was searched, and it is not the "could
# not confirm it is green" sentence, which sends somebody to the override (L11, L36).
two_repos SUCCESS
out=$(run_hook "$dir" "gh pr merge 7 --repo nobody/there $PIN")
if denied "$out"; then pass; else fail "a pull request that does not exist was allowed to merge: $out"; fi
if says "$out" "no pull request #7 was found in nobody/there"; then pass; else
  fail "the not found refusal does not say so, naming the repository searched: $out"
fi
if holds "$out" "Cannot verify CI" || holds "$out" "ALLOW_RED_MERGE"; then
  fail "the not found refusal reads as an unconfirmed verdict or offers the override: $out"
else pass; fi
# The same from the folder, with no --repo: it names the folder's repository.
out=$(run_hook "$dir" "gh pr merge 7 $PIN")
if denied "$out" && says "$out" "no pull request #7 was found in acme/widget"; then pass; else
  fail "the not found refusal from the session folder does not name acme/widget: $out"
fi
rm -rf "$dir"

# gh FAILING is not gh finding nothing: that stays "could not verify", naming where it looked.
two_repos SUCCESS
out=$(GH_OFFLINE=1 run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out" && holds "$out" "Cannot verify CI" && holds "$out" "other/repo"; then pass; else
  fail "gh failing to answer was not refused as unverifiable, naming the repository: $out"
fi
if says "$out" "was found in"; then fail "a gh failure was reported as the pull request not existing: $out"; else pass; fi
rm -rf "$dir"

# A repository named by --repo is not the folder the gate stands in, so the folder's files say
# nothing about it. A merge tool the NAMED repository carries still has to be used, read from that
# repository, or naming it would be a way round the tool rule.
two_repos SUCCESS
mkdir -p "$dir/remote/repos/other/repo/contents/tools"
: > "$dir/remote/repos/other/repo/contents/tools/wait_for_checks.py"
out=$(run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out" && holds "$out" "wait_for_checks.py 7 --merge"; then pass; else
  fail "a merge named by --repo skipped that repository's own merge tool: $out"
fi
rm -rf "$dir"
# And the folder's OWN tool does not stand in for the named repository's.
two_repos SUCCESS
mkdir -p "$dir/repo/tools"; : > "$dir/repo/tools/wait_for_checks.py"
out=$(run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out"; then fail "the session folder's merge tool was demanded for another repository: $out"; else pass; fi
rm -rf "$dir"
# When the gate cannot tell whether the named repository carries a tool, it refuses in its own words.
two_repos SUCCESS
out=$(GH_API_BROKEN=1 run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out" && says "$out" "could not tell whether other/repo"; then pass; else
  fail "an unreadable tool probe did not refuse in its own words: $out"
fi
rm -rf "$dir"

# No checks at all in the named repository: its workflows are read from it, not from the folder.
two_repos none
out=$(run_hook "$dir" "gh pr merge 7 --repo other/repo --squash")
if denied "$out"; then fail "a named repository with no workflows was blocked for having no checks: $out"; else pass; fi
mkdir -p "$dir/remote/repos/other/repo/contents/.github"
: > "$dir/remote/repos/other/repo/contents/.github/workflows"
out=$(run_hook "$dir" "gh pr merge 7 --repo other/repo --squash")
if denied "$out" && holds "$out" "other/repo"; then pass; else
  fail "a named repository that has workflows was merged with no checks: $out"
fi
rm -rf "$dir"
unset FIXTURE GH_CALL_LOG

echo "block-red-merge: the reader the shared library needs (#475)"

# Which pull request and which repository the merge names are read with python3 in
# lib/merge-target.sh. Where that reader is absent BOTH come back empty, so this gate asked gh
# about whatever pull request the current branch resolves to and merged this one on that answer.
# It has to refuse, and refuse BY NAME: "no pull request was found" is a true sentence about a
# different fault, and it sends somebody to name a repository that was never the problem (L11).
#
# The tools the hook needs, its fake gh included, are linked into a bare directory so nothing
# else on this machine's PATH can answer for python3.
nopython_bin() {  # $1 = a fixture dir holding bin/gh ; prints a bin directory with no python3
  local out="$1/nopython" t p
  mkdir -p "$out"
  for t in bash sh git jq grep sed awk tr cat cut head sort dirname basename env uname mkdir mv rm; do
    p="$(command -v "$t" 2>/dev/null)"
    [ -n "$p" ] && [ "$p" != "$1/bin/$t" ] && ln -s "$p" "$out/$t" 2>/dev/null
  done
  ln -s "$1/bin/gh" "$out/gh" 2>/dev/null
  printf '%s' "$out"
}

# GREEN, deliberately: the strong form. This is the fixture the gate LETS THROUGH when it can
# read the command, so a refusal here can only be the missing reader's doing (L159).
dir=$(make_repo without-tool "$GREEN")
nopy="$(nopython_bin "$dir")"
if PATH="$nopy" bash -c 'command -v python3 >/dev/null 2>&1'; then
  fail "the bare directory still reaches a python3, so this case measures nothing"
else pass; fi
out=$(printf '{"tool_input":{"command":%s},"cwd":%s}' \
  "$(printf '%s' "gh pr merge 7 --squash --match-head-commit $HEAD_SHA" \
     | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
  "$(printf '%s' "$dir/repo" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
  | (cd "$dir/repo" && PATH="$nopy" bash "$HOOK"))
if denied "$out"; then pass; else
  fail "with no python3 the gate merged a pull request it could not identify: $out"; fi
if says "$out" "python3"; then pass; else
  fail "the refusal does not name the reader that is missing: $out"; fi
# And it must not read as a pull request nobody could find, which is the message this replaces.
if says "$out" "was found in"; then
  fail "the missing reader was reported as the pull request not existing: $out"; else pass; fi
# The control, same fixture and same command with python3 on PATH: it merges. So the refusal
# above is the reader's absence rather than a fixture that refuses everything (L159).
if denied "$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; then
  fail "the control case refused a green pinned merge, so the case above proves nothing"
else pass; fi
rm -rf "$dir"

echo "block-red-merge: the reader the PAYLOAD needs (#480)"

# The command this gate judges is read out of the hook payload, which is JSON. That read used to be
# a bare jq, one line above the `command -v gh` that names gh: with no jq the command came back
# EMPTY, mt_is_pr_merge answered no, and the gate exited 0 on every merge with nothing said. An
# absent reader is the one failure that looks exactly like a clean run (L490, L42, L98).
#
# Everything past that read is jq's too: gh's answer about the checks arrives as JSON and the
# refusal itself is built with jq. So jq's absence is refused whether or not python3 is there.
bin_without() {  # $1 = a fixture dir holding bin/gh, $2.. = the tools to leave OUT
  local out="$1/without-$2" t p drop
  mkdir -p "$out"
  for t in bash sh git jq python3 grep sed awk tr cat cut head sort dirname basename env uname mkdir mv rm; do
    drop=0
    for p in "${@:2}"; do [ "$t" = "$p" ] && drop=1; done
    [ "$drop" = 1 ] && continue
    p="$(command -v "$t" 2>/dev/null)"
    [ -n "$p" ] && [ "$p" != "$1/bin/$t" ] && ln -s "$p" "$out/$t" 2>/dev/null
  done
  ln -s "$1/bin/gh" "$out/gh" 2>/dev/null
  printf '%s' "$out"
}

NOREAD_OUT=""; NOREAD_RC=0
run_hook_on() {  # $1 = repo dir, $2 = bin dir, $3 = command ; stdout and stderr together, with rc
  NOREAD_OUT="$(printf '{"tool_input":{"command":%s},"cwd":%s}' \
    "$(printf '%s' "$3" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
    "$(printf '%s' "$1/repo" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
    | (cd "$1/repo" && PATH="$2" bash "$HOOK" 2>&1))"
  NOREAD_RC=$?
}

# GREEN, deliberately: the fixture this gate LETS THROUGH when it can read the command, so a
# refusal here can only be the missing reader's doing (L159).
dir=$(make_repo without-tool "$GREEN")
noread="$(bin_without "$dir" jq python3)"
if PATH="$noread" bash -c 'command -v jq >/dev/null 2>&1 || command -v python3 >/dev/null 2>&1'; then
  fail "the bare directory still reaches a jq or a python3, so these cases measure nothing"
else pass; fi

run_hook_on "$dir" "$noread" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA"
if [ "$NOREAD_RC" -eq 2 ]; then pass; else
  fail "with no payload reader at all the gate allowed the merge (rc=$NOREAD_RC): $NOREAD_OUT"; fi
if says "$NOREAD_OUT" "jq"; then pass; else
  fail "the refusal does not name jq, which is one of the two readers that is missing: $NOREAD_OUT"; fi
if says "$NOREAD_OUT" "python3"; then pass; else
  fail "the refusal does not name python3, the other reader it would have accepted: $NOREAD_OUT"; fi

# A command that cannot be a merge is not refused, however bare the PATH is. Without this the gate
# would refuse every Bash call on such a machine, which is a gate nobody keeps (L36, L54).
run_hook_on "$dir" "$noread" "ls -la"
if [ "$NOREAD_RC" -eq 0 ] && [ -z "$NOREAD_OUT" ]; then pass; else
  fail "an ordinary command was refused because the payload could not be read (rc=$NOREAD_RC): $NOREAD_OUT"; fi

# The documented override still works, or the refusal is one nothing in the session can clear
# (L109). It is read off the payload text, because the command itself cannot be parsed here. The
# pass says which rules went unchecked (claude-config#4867), which a later section holds in full.
run_hook_on "$dir" "$noread" "ALLOW_RED_MERGE=1 gh pr merge 7 --squash"
if [ "$NOREAD_RC" -eq 0 ] && says "$NOREAD_OUT" "could not be checked"; then pass; else
  fail "the visible override did not clear the unreadable payload refusal, saying what went unchecked (rc=$NOREAD_RC): $NOREAD_OUT"; fi

# jq alone missing, python3 present: the command IS readable, so the gate knows this is a merge,
# and it must still refuse, because nothing left on the machine can tell a green rollup from a red
# one. This is the half that a python3 shaped fix would have left passing silently.
nojq="$(bin_without "$dir" jq)"
if PATH="$nojq" bash -c 'command -v jq >/dev/null 2>&1'; then
  fail "the bare directory still reaches a jq, so this case measures nothing"
else pass; fi
if PATH="$nojq" bash -c 'command -v python3 >/dev/null 2>&1'; then pass; else
  fail "the bare directory has no python3 either, so this case cannot separate the two"; fi
run_hook_on "$dir" "$nojq" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA"
if [ "$NOREAD_RC" -eq 2 ]; then pass; else
  fail "with no jq the gate allowed the merge (rc=$NOREAD_RC): $NOREAD_OUT"; fi
if says "$NOREAD_OUT" "jq"; then pass; else
  fail "the refusal does not name jq: $NOREAD_OUT"; fi

# The control, the same fixture and the same command with both readers on PATH: it merges. So
# every refusal above is the reader's absence rather than a fixture that refuses everything (L159).
if denied "$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; then
  fail "the control case refused a green pinned merge, so the cases above prove nothing"
else pass; fi
rm -rf "$dir"

echo "block-red-merge: the branch holds the base branch's current tip (#766)"

# On 2026-10-04 slate main went red after two pull requests that were each green: #3231
# merged, then #3237, branched before #3231 landed, merged without ever being tested against it
# (L85). A green rollup is earned against whatever base the branch was built on, so it says nothing
# about the combination main will hold unless the branch already contains main's current tip.
#
# The fake gh answers the compare call from GH_COMPARE_JSON, logs it to GH_COMPARE_LOG, and fails it
# under GH_COMPARE_FAIL, so each case states the answer it is about.
UPTODATE_PR='{"number":7,"baseRefName":"trunk","statusCheckRollup":[{"name":"tests","conclusion":"SUCCESS"}],"headRefOid":"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678","url":"https://github.com/acme/widget/pull/7","mergeStateStatus":"CLEAN"}'
BEHIND3='{"status":"diverged","ahead_by":2,"behind_by":3,"base_commit":{"sha":"ffffeeee00001111222233334444555566667777"}}'
AHEAD='{"status":"ahead","ahead_by":2,"behind_by":0,"base_commit":{"sha":"ffffeeee00001111222233334444555566667777"}}'
SAME='{"status":"identical","ahead_by":0,"behind_by":0}'
PINNED="gh pr merge 7 --squash --match-head-commit $HEAD_SHA"
GH_COMPARE_LOG=""; export GH_COMPARE_LOG
compare_dir() {  # $1 = the pull request json ; sets dir and a fresh GH_COMPARE_LOG
  dir=$(make_repo without-tool "$1")
  GH_COMPARE_LOG="$dir/compare.log"; : > "$GH_COMPARE_LOG"
}
behind_refusal() { denied "$1" && holds "$1" "does not contain the current tip"; }

# 1. Behind the base is refused, in this rule's own words, naming how far behind and the command
#    that fixes it, and saying to wait for the new checks. A refusal that only says "behind" leaves
#    the reader to work out the remedy, and merging straight after updating would merge checks that
#    have not run yet (L111).
compare_dir "$UPTODATE_PR"
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "$PINNED")
if behind_refusal "$out"; then pass; else fail "a pull request 3 commits behind its base was merged: $out"; fi
if holds "$out" "3 commits behind trunk"; then pass; else fail "the refusal does not say how far behind, against which base: $out"; fi
if holds "$out" "gh pr update-branch 7 --repo acme/widget"; then pass; else fail "the refusal does not hand over the update command: $out"; fi
if says "$out" "wait for the new checks"; then pass; else fail "the refusal does not say to wait for the new checks: $out"; fi
if holds "$out" "ALLOW_BEHIND_MERGE=1"; then pass; else fail "the refusal does not name its own override: $out"; fi
# #851: and the one step remedy, carrying this merge's own method so it merges the same way.
if holds "$out" "bash ~/.claude/hooks/lib/merge-when-ready.sh 7 --repo acme/widget --squash ."; then pass; else fail "#851 the refusal does not hand over the one step update, wait and merge: $out"; fi
rm -rf "$dir"
# #1351: merge-when-ready.sh no longer hands gh --delete-branch (it deletes the branch itself after
# moving stacked pull requests, #1337), so the merge this gate judges from it never carries the flag.
# The helper says it was asked to delete through MWR_DELETE_BRANCH=1, and the hint carries it, or
# following the hint exactly merges and leaves the branch on GitHub.
compare_dir "$UPTODATE_PR"
out=$(MWR_DELETE_BRANCH=1 GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "$PINNED")
if behind_refusal "$out" && holds "$out" "bash ~/.claude/hooks/lib/merge-when-ready.sh 7 --repo acme/widget --squash --delete-branch ."; then pass; else fail "#1351 the hint drops --delete-branch the helper was asked for: $out"; fi
out=$(MWR_DELETE_BRANCH=1 GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "gh pr merge 7 --squash --delete-branch --match-head-commit $HEAD_SHA")
if behind_refusal "$out" && holds "$out" "merge-when-ready.sh 7 --repo acme/widget --squash --delete-branch ." && ! holds "$out" "--delete-branch --delete-branch"; then pass; else fail "#1351 a typed --delete-branch and the helper's word together name the flag once: $out"; fi
out=$(MWR_DELETE_BRANCH= GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "$PINNED")
if behind_refusal "$out" && ! holds "$out" "--delete-branch"; then pass; else fail "#1351 the hint names --delete-branch nobody asked for: $out"; fi
rm -rf "$dir"
# #1351: gh takes the short spellings too (-s, -m, -r, -d, and clustered like -sd), and the hint
# names the method and the delete whichever spelling was typed. Only the merge's own words count:
# a value such as a --body, or another command on the line, is not the merge asking for anything.
compare_dir "$UPTODATE_PR"
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "gh pr merge 7 -s -d --match-head-commit $HEAD_SHA")
if behind_refusal "$out" && holds "$out" "merge-when-ready.sh 7 --repo acme/widget --squash --delete-branch ."; then pass; else fail "#1351 the hint drops a method and delete typed as -s -d: $out"; fi
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "gh pr merge 7 -sd --match-head-commit $HEAD_SHA")
if behind_refusal "$out" && holds "$out" "merge-when-ready.sh 7 --repo acme/widget --squash --delete-branch ."; then pass; else fail "#1351 the hint drops a method and delete typed as one cluster, -sd: $out"; fi
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "gh pr merge 7 -r --body 'not -m, not --delete-branch' --match-head-commit $HEAD_SHA")
if behind_refusal "$out" && holds "$out" "merge-when-ready.sh 7 --repo acme/widget --rebase ." && ! holds "$out" "--merge ." && ! holds "$out" "--rebase --delete-branch"; then pass; else fail "#1351 the hint reads -r, and nothing out of the --body: $out"; fi
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "echo -d --delete-branch && gh pr merge 7 -m --match-head-commit $HEAD_SHA")
if behind_refusal "$out" && holds "$out" "merge-when-ready.sh 7 --repo acme/widget --merge ." && ! holds "$out" "--merge --delete-branch"; then pass; else fail "#1351 the hint takes a flag from a command that is not the merge: $out"; fi
rm -rf "$dir"

# One commit behind reads in the singular.
compare_dir "$UPTODATE_PR"
out=$(GH_COMPARE_JSON='{"status":"behind","ahead_by":0,"behind_by":1}' run_hook "$dir" "$PINNED")
if behind_refusal "$out" && holds "$out" "1 commit behind trunk"; then pass; else
  fail "a pull request one commit behind was not refused in the singular: $out"
fi
rm -rf "$dir"

# 2. Up to date passes, and the question was asked about the pull request's OWN base by name, so a
#    repository whose base is not called main is judged against the right branch.
compare_dir "$UPTODATE_PR"
out=$(GH_COMPARE_JSON="$AHEAD" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "an up to date green pinned pull request was refused: $out"; else pass; fi
if grep -qF "repos/acme/widget/compare/trunk...$HEAD_SHA" "$GH_COMPARE_LOG"; then pass; else
  fail "the comparison was not asked about this repository's base and the judged head: $(cat "$GH_COMPARE_LOG")"
fi
rm -rf "$dir"
compare_dir "$UPTODATE_PR"
out=$(GH_COMPARE_JSON="$SAME" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "a head identical to its base tip was refused: $out"; else pass; fi
rm -rf "$dir"

# 3. A base that cannot be read refuses, in its own words, rather than reading as up to date (L42).
#    Three ways: the comparison fails, it answers without the fields, and the pull request names no
#    base at all.
compare_dir "$UPTODATE_PR"
out=$(GH_COMPARE_FAIL=1 run_hook "$dir" "$PINNED")
if denied "$out" && says "$out" "could not read" && holds "$out" "ALLOW_BEHIND_MERGE=1"; then pass; else
  fail "a comparison gh could not make was not refused as unreadable: $out"
fi
if holds "$out" "commits behind"; then fail "an unreadable base was reported as a measured distance: $out"; else pass; fi
rm -rf "$dir"
compare_dir "$UPTODATE_PR"
out=$(GH_COMPARE_JSON='{}' run_hook "$dir" "$PINNED")
if denied "$out" && says "$out" "could not read"; then pass; else
  fail "a comparison answer with no status was read as up to date: $out"
fi
rm -rf "$dir"
compare_dir "$(printf '%s' "$UPTODATE_PR" | sed 's/"baseRefName":"trunk",//')"
out=$(GH_COMPARE_JSON="$AHEAD" run_hook "$dir" "$PINNED")
if denied "$out" && says "$out" "base branch"; then pass; else
  fail "a pull request whose base gh did not name was merged: $out"
fi
rm -rf "$dir"

# And a pull request whose repository nothing can name (no url from gh, no --repo, no GitHub remote)
# refuses rather than leaving gh to fill a placeholder from whatever folder it runs in (#418).
compare_dir "$(printf '%s' "$UPTODATE_PR" | sed 's#"url":"https://github.com/acme/widget/pull/7",##')"
out=$(GH_COMPARE_JSON="$AHEAD" run_hook "$dir" "$PINNED")
if denied "$out" && says "$out" "could name the repository"; then pass; else
  fail "a pull request in a repository nothing could name was merged: $out"
fi
if [ -s "$GH_COMPARE_LOG" ]; then fail "the comparison was asked without a repository to name"; else pass; fi
rm -rf "$dir"

# 4. GitHub's own BEHIND is a second signal: it refuses even where the comparison read clean.
compare_dir "$(printf '%s' "$UPTODATE_PR" | sed 's/"CLEAN"/"BEHIND"/')"
out=$(GH_COMPARE_JSON="$AHEAD" run_hook "$dir" "$PINNED")
if behind_refusal "$out"; then pass; else fail "GitHub reporting the branch BEHIND was ignored: $out"; fi
rm -rf "$dir"
# And UNKNOWN, which GitHub answers while still working mergeability out, is evidence of nothing:
# the comparison decides.
compare_dir "$(printf '%s' "$UPTODATE_PR" | sed 's/"CLEAN"/"UNKNOWN"/')"
out=$(GH_COMPARE_JSON="$AHEAD" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "an UNKNOWN merge state refused a branch the comparison read as up to date: $out"; else pass; fi
rm -rf "$dir"

# 5. The override skips this rule and only this rule (L448).
compare_dir "$UPTODATE_PR"
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "ALLOW_BEHIND_MERGE=1 $PINNED")
if denied "$out"; then fail "the up to date rule's own override did not let a behind merge through: $out"; else pass; fi
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "ALLOW_BEHIND_MERGE=1 gh pr merge 7 --squash")
if denied "$out" && holds "$out" "--match-head-commit $HEAD_SHA"; then pass; else
  fail "the up to date override also skipped the commit pin: $out"
fi
rm -rf "$dir"
compare_dir "$(printf '%s' "$UPTODATE_PR" | sed 's/"SUCCESS"/"FAILURE"/')"
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "ALLOW_BEHIND_MERGE=1 $PINNED")
if denied "$out" && holds "$out" "is not green"; then pass; else
  fail "the up to date override let a red pull request through: $out"
fi
rm -rf "$dir"
# And no other rule's override answers for this one.
compare_dir "$UPTODATE_PR"
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "ALLOW_UNPINNED_MERGE=1 gh pr merge 7 --squash")
if behind_refusal "$out"; then pass; else fail "the pin's override let a behind branch through: $out"; fi
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "SKIP_MERGE_TOOL=1 $PINNED")
if behind_refusal "$out"; then pass; else fail "the merge tool override let a behind branch through: $out"; fi
rm -rf "$dir"

# 6. A repository with no checks is unaffected, as it is by the pin: there is no verdict to have
#    been earned against an old base. And it is not even asked, so it cannot be refused for a
#    comparison it never needed.
compare_dir "$NONE_CLEAN"
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "gh pr merge 7 --squash")
if denied "$out"; then fail "a repo with no checks was refused for being behind: $out"; else pass; fi
if [ -s "$GH_COMPARE_LOG" ]; then fail "a repo with no checks was asked the up to date question"; else pass; fi
rm -rf "$dir"

# 7. A merge naming its repository with --repo from a folder that is not that repository (a worktree
#    or /private/tmp) is compared, and told to update, in the repository it names.
two_repos_766() {
  dir=$(make_two_repos)
  FIXTURE="$dir"; GH_CALL_LOG="$dir/gh-calls.log"; GH_COMPARE_LOG="$dir/compare.log"
  export FIXTURE GH_CALL_LOG; : > "$GH_CALL_LOG"; : > "$GH_COMPARE_LOG"
  printf '{"number":7,"baseRefName":"develop","statusCheckRollup":[{"name":"tests","conclusion":"SUCCESS"}],"url":"https://github.com/other/repo/pull/7","headRefOid":"%s"}' "$HEAD_SHA" > "$dir/prs/other_repo"
}
two_repos_766
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "gh pr merge 7 --repo other/repo $PINNED")
if behind_refusal "$out" && holds "$out" "gh pr update-branch 7 --repo other/repo" && holds "$out" "behind develop"; then pass; else
  fail "a behind merge named by --repo was not refused about that repository: $out"
fi
if grep -qF "repos/other/repo/compare/develop...$HEAD_SHA" "$GH_COMPARE_LOG"; then pass; else
  fail "the comparison was not asked of the repository the merge names: $(cat "$GH_COMPARE_LOG")"
fi
out=$(GH_COMPARE_JSON="$AHEAD" run_hook "$dir" "gh pr merge 7 --repo other/repo $PINNED")
if denied "$out"; then fail "an up to date merge named by --repo was refused: $out"; else pass; fi
rm -rf "$dir"
unset FIXTURE GH_CALL_LOG
GH_COMPARE_LOG=""

echo "block-red-merge: every merge in a command is judged, not only the first (#1062)"

# The gate judged the FIRST merge in a command: its directory, its number, its checks. So a pinned
# merge of a green pull request followed by a merge of a RED one in another checkout was allowed,
# and the red one landed with nobody having read its checks. gh answers by number here, so only
# the second merge is red.
dir=$(make_repo without-tool "$GREEN")
dir2=$(make_repo without-tool "$GREEN")
cat > "$dir/bin/gh" <<EOF
#!/usr/bin/env bash
case "\$*" in
  *"/compare/"*) printf '%s\n' '{"status":"ahead","ahead_by":1,"behind_by":0}' ;;
  *"/actions/runs"*) printf '%s\n' '{"total_count":0,"workflow_runs":[]}' ;;
  *"pr view 8"*) printf '%s\n' '$RED' ;;
  *"pr view"*) printf '%s\n' '$GREEN' ;;
esac
EOF
chmod +x "$dir/bin/gh"
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then fail "control: the first merge alone, green and pinned, was refused: $out"; else pass; fi
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA; cd $dir2/repo && gh pr merge 8 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then pass; else
  fail "a second merge, of a red pull request in another checkout, was let through on the first one's green: $out"
fi
if says "$out" "more than one pull request"; then pass; else
  fail "the refusal does not say the command merges more than one pull request: $out"
fi
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA && gh pr merge 8 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then pass; else
  fail "a second merge of another pull request in the same checkout was let through: $out"
fi
rm -rf "$dir" "$dir2"

echo "block-red-merge: a merge behind a cd nothing can read is not the session's pull request (#5151)"

# The checks of the session's pull request say nothing about whichever pull request gh resolves
# in $X, and the commit pin cannot stand in for the refusal: it is asked for on a green reading
# alone, so a session pull request with no checks pins nothing (claude-config#5151).
UNREAD_CD='behind a cd that cannot be read before the command runs'
dir=$(make_repo without-tool "$NONE_CLEAN")
out=$(run_hook "$dir" 'gh pr merge --squash')
if denied "$out"; then fail "#5151 control: a merge of a pull request with no checks, in a repository with no CI, was refused: $out"; else pass; fi
out=$(run_hook "$dir" 'cd "$X" && gh pr merge --squash')
if denied "$out" && says "$out" "$UNREAD_CD"; then pass; else
  fail "#5151 a merge behind a cd to a variable went through on the session's pull request, which has no checks and so asks for no pin: $out"
fi
out=$(run_hook "$dir" "cd $dir/no-such-folder && gh pr merge 7 --squash")
if denied "$out" && says "$out" "$UNREAD_CD"; then pass; else
  fail "#5151 a merge behind a cd to a folder that is not there went through on the session's pull request: $out"
fi
out=$(run_hook "$dir" 'cd "$X" && ALLOW_RED_MERGE=1 gh pr merge --squash')
if denied "$out" && says "$out" "$UNREAD_CD"; then pass; else
  fail "#5151 the override let through a merge behind a cd to a variable: $out"
fi
rm -rf "$dir"
dir=$(make_repo without-tool "$GREEN")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then fail "#5151 control: a green, pinned merge behind no cd was refused: $out"; else pass; fi
out=$(run_hook "$dir" "cd \"\$X\" && gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out" && says "$out" "$UNREAD_CD"; then pass; else
  fail "#5151 a merge behind a cd to a variable went through pinned to the head of the session's pull request: $out"
fi
out=$(run_hook "$dir" 'cd "$X" && gh pr merge 7 --squash')
if denied "$out" && says "$out" "$UNREAD_CD" && ! says "$out" "is green"; then pass; else
  fail "#5151 a merge behind a cd to a variable was answered with the session's pull request's checks: $out"
fi
out=$(run_hook "$dir" "cd $dir/repo && gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then fail "#5151 control: a green, pinned merge behind a cd that can be read was refused: $out"; else pass; fi
rm -rf "$dir"

echo "block-red-merge: a fast check reporting first is not the head's CI (#1087)"

# Slate #3645 was merged on 2026-10-12 with one check on its head, a green one from a separate fast
# workflow, while its CI run had existed for a minute waiting on a concurrency group with no jobs
# yet. The gate judged the checks that had reported, found them green, and allowed it. An unfinished
# workflow run for the head is the record that more checks are coming, whatever they are called.
RUNS_CI_PENDING='{"total_count":2,"workflow_runs":[{"name":"CI","status":"pending","conclusion":null},{"name":"Merge-gap guard","status":"completed","conclusion":"success"}]}'
RUNS_DONE='{"total_count":2,"workflow_runs":[{"name":"CI","status":"completed","conclusion":"success"},{"name":"Merge-gap guard","status":"completed","conclusion":"success"}]}'
FAST_ONLY='{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[{"__typename":"CheckRun","name":"merge-gap","workflowName":"Merge-gap guard","conclusion":"SUCCESS","startedAt":"2026-10-12T22:24:49Z"}],"headRefOid":"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678"}'
PINNED="gh pr merge 7 --squash --match-head-commit $HEAD_SHA"
dir=$(make_repo without-tool "$FAST_ONLY")
GH_RUNS_LOG="$dir/runs.log"; export GH_RUNS_LOG
out=$(GH_RUNS_JSON="$RUNS_CI_PENDING" run_hook "$dir" "$PINNED")
if denied "$out"; then pass; else fail "a head whose CI run had not registered its checks was allowed on one fast green check: $out"; fi
if holds "$out" "CI (pending)"; then pass; else fail "the refusal does not name the run still to report: $out"; fi
if holds "$out" "merge-when-ready.sh 7"; then pass; else fail "the refusal does not hand over the helper that waits for it: $out"; fi
out=$(MWR_DELETE_BRANCH=1 GH_RUNS_JSON="$RUNS_CI_PENDING" run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "merge-when-ready.sh 7 --repo acme/widget --squash --delete-branch ."; then pass; else fail "#1351 the pending runs hint drops --delete-branch the helper was asked for: $out"; fi
if grep -qF "repos/acme/widget/actions/runs?head_sha=$HEAD_SHA" "$GH_RUNS_LOG"; then pass; else
  fail "the runs were not read for the judged head in this repository: $(cat "$GH_RUNS_LOG")"
fi
out=$(GH_RUNS_JSON="$RUNS_DONE" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "control: every run finished and every check green was refused: $out"; else pass; fi
# An answer that is not a list of runs is not "no runs" (L42).
out=$(GH_RUNS_JSON='{"message":"Not Found"}' run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "could not read which workflow runs"; then pass; else
  fail "an unreadable runs answer was read as nothing still to come: $out"
fi
rm -rf "$dir"
unset GH_RUNS_LOG

echo "block-red-merge: the gate's own reads are asked again on a dropped connection (#1081)"

# Since #1070 merge-when-ready.sh retries its own reads, but this gate's one shot reads still turned a
# TLS timeout into a refusal that stopped the merge after the whole CI wait. A transient failure is
# asked again (a few tries, through BRM_SLEEP); a refusal is believed at once; and a read that never
# answers still refuses.
BRM_SLEEP_LOG="$(mktemp)"; export BRM_SLEEP_LOG
sleeps() { grep -c . "$BRM_SLEEP_LOG" 2>/dev/null || true; }
fails_file() {  # $@ = one error per line, each spent by one call
  local f; f="$(mktemp)"; printf '%s\n' "$@" > "$f"; printf '%s' "$f"
}
TLS='Post "https://api.github.com/graphql": net/http: TLS handshake timeout'
RESET='Get "https://api.github.com/repos/acme/widget/compare/main...x": read tcp 10.0.0.2:51234->140.82.112.6:443: read: connection reset by peer'

dir=$(make_repo without-tool "$GREEN")
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$TLS")
out=$(GH_VIEW_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "#1081 a pull request read that failed once with a TLS timeout refused the merge: $out"; else pass; fi
if [ "$(sleeps)" = 1 ]; then pass; else fail "#1081 the pull request read was not asked again after one wait ($(sleeps) waits)"; fi
rm -f "$f"

: > "$BRM_SLEEP_LOG"
f=$(fails_file "$TLS" "$TLS" "$TLS" "$TLS" "$TLS")
out=$(GH_VIEW_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "TLS handshake timeout"; then pass; else fail "#1081 a pull request read that never answered did not refuse naming the error: $out"; fi
if [ "$(sleeps)" = 2 ]; then pass; else fail "#1081 a read that kept failing was not tried three times in all ($(sleeps) waits)"; fi
rm -f "$f"

: > "$BRM_SLEEP_LOG"
f=$(fails_file "GraphQL: Could not resolve to a PullRequest with the number of 7. (repository.pullRequest)")
out=$(GH_VIEW_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out"; then pass; else fail "#1081 a pull request GitHub says is not there was allowed: $out"; fi
if [ "$(sleeps)" = 0 ]; then pass; else fail "#1081 a real answer (not found) was asked again ($(sleeps) waits)"; fi
rm -f "$f"

: > "$BRM_SLEEP_LOG"
f=$(fails_file "$RESET")
out=$(GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "#1081 a compare that was reset once refused the merge: $out"; else pass; fi
if [ "$(sleeps)" = 1 ]; then pass; else fail "#1081 the compare was not asked again after one wait ($(sleeps) waits)"; fi
rm -f "$f"

: > "$BRM_SLEEP_LOG"
out=$(GH_COMPARE_FAIL=1 run_hook "$dir" "$PINNED")
if denied "$out" && says "$out" "could not read"; then pass; else fail "#1081 a compare that kept failing with a server error was not refused: $out"; fi
if [ "$(sleeps)" = 2 ]; then pass; else fail "#1081 a compare that kept failing was not tried three times ($(sleeps) waits)"; fi

: > "$BRM_SLEEP_LOG"
f=$(fails_file "gh: Server Error (HTTP 502)")
out=$(GH_RUNS_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "#1081 a runs read that failed once with a 502 refused the merge: $out"; else pass; fi
if [ "$(sleeps)" = 1 ]; then pass; else fail "#1081 the runs read was not asked again after one wait ($(sleeps) waits)"; fi
rm -f "$f"

: > "$BRM_SLEEP_LOG"
f=$(fails_file "gh: Resource not accessible by integration (HTTP 403)")
out=$(GH_RUNS_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "HTTP 403"; then pass; else fail "#1081 a runs read GitHub refused was not refused naming GitHub's answer: $out"; fi
if [ "$(sleeps)" = 0 ]; then pass; else fail "#1081 a refusal (403) was asked again ($(sleeps) waits)"; fi
rm -f "$f"

# The retries live inside the gate's own budget, well inside the 30 seconds the harness gives it (a
# setting, not a measurement): a gate killed for overrunning says nothing, which is no refusal at all.
# With no budget left, a transient failure is not asked again and the read refuses.
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$RESET")
out=$(BRM_READ_BUDGET_SECONDS=0 GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out"; then pass; else fail "#1081 with no retry budget left a failed compare was allowed: $out"; fi
if [ "$(sleeps)" = 0 ]; then pass; else fail "#1081 a retry was made past the budget ($(sleeps) waits)"; fi
rm -f "$f"

# The budget is TIME SPENT since the hook started, not a count (claude-config#3220). With the hook's
# clock started 99 seconds into a 100 second budget, a 2 second retry would end past it and is not
# made, whatever the speed of the Mac; the same read with the clock at its real start is asked again.
# The pair is the control: without the clock, the first case's 0 is a 1. Every number here is a
# setting the case chooses, not a measurement.
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$RESET")
out=$(BASH_ENV="$(clock_at 99)" BRM_READ_BUDGET_SECONDS=100 GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && [ "$(sleeps)" = 0 ]; then pass; else fail "#3220 a retry was made with 99 of the budget's 100 seconds spent ($(sleeps) waits): $out"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$RESET")
out=$(BRM_READ_BUDGET_SECONDS=100 GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "#3220 with the budget unspent a compare reset once refused the merge: $out"; else pass; fi
if [ "$(sleeps)" = 1 ]; then pass; else fail "#3220 with the budget unspent the compare was not asked again after one wait ($(sleeps) waits)"; fi
rm -f "$f"
# The gate's own default, with no setting from the suite or the helper: a hook that has already spent
# 11 seconds makes no 2 second retry, so the default is still at most 12 seconds of the hook's time
# (the 11 is a setting this case chooses, not a measurement).
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$RESET")
out=$(unset BRM_READ_BUDGET_SECONDS; BASH_ENV="$(clock_at 11)" GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && [ "$(sleeps)" = 0 ]; then pass; else fail "#3220 the gate's default budget made a retry after 11 seconds spent ($(sleeps) waits): $out"; fi
rm -f "$f"

echo "block-red-merge: a refused sign in is asked again, and said as one (claude-config#1615)"
# GitHub answering 401 to a request that carried no token, as it did to merge-when-ready.sh 1606 three
# times at a load average of 342 on 2026-10-23, is asked again; one that outlasts the tries refuses in
# its own words, never as gh failing to read the pull request (L11), and never allows.
SIGNIN='HTTP 401: Requires authentication (https://api.github.com/graphql)'
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$SIGNIN")
out=$(GH_VIEW_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "#1615 a pull request read refused once refused the merge: $out"; else pass; fi
if [ "$(sleeps)" = 1 ]; then pass; else fail "#1615 the refused sign in was not asked again after one wait ($(sleeps) waits)"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$SIGNIN" "$SIGNIN" "$SIGNIN" "$SIGNIN" "$SIGNIN")
out=$(GH_VIEW_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "GitHub refused the sign in 3 times reading the pull request #7"; then pass; else fail "#1615 a pull request read refused every time was not refused as a refused sign in: $out"; fi
if holds "$out" "gh pr view failed"; then fail "#1615 a refused sign in was said as gh failing: $out"; else pass; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "gh: Requires authentication (HTTP 401)")
out=$(GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "#1615 a compare refused once refused the merge: $out"; else pass; fi
if [ "$(sleeps)" = 1 ]; then pass; else fail "#1615 the refused compare was not asked again after one wait ($(sleeps) waits)"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "gh: Requires authentication (HTTP 401)" "gh: Requires authentication (HTTP 401)" "gh: Requires authentication (HTTP 401)")
out=$(GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "GitHub refused the sign in 3 times"; then pass; else fail "#1615 a compare refused every time was not refused as a refused sign in: $out"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "gh: Requires authentication (HTTP 401)" "gh: Requires authentication (HTTP 401)" "gh: Requires authentication (HTTP 401)")
out=$(GH_RUNS_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "GitHub refused the sign in 3 times"; then pass; else fail "#1615 a runs read refused every time was not refused as a refused sign in: $out"; fi
rm -f "$f"

echo "block-red-merge: a network to GitHub that failed every try is refused as that (claude-config#1728)"
# Since #1675 this gate asks a failed connection again, but once its tries ran out it refused in its
# generic words ("gh pr view failed", "GitHub's comparison of the two did not answer"), which read as
# GitHub refusing (L11). The dial failure is the one that stopped #1732 on 2026-10-25, word for word;
# the reset is a connection made and then lost, said as lost.
DIAL='Post "https://api.github.com/graphql": dial tcp 140.82.113.6:443: connect: can'"'"'t assign requested address'
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$DIAL" "$DIAL" "$DIAL" "$DIAL" "$DIAL")
out=$(GH_VIEW_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "could not connect to GitHub 3 times reading the pull request #7"; then pass; else fail "#1728 a pull request read whose network failed every try was not refused as the connection: $out"; fi
if holds "$out" "gh pr view failed"; then fail "#1728 a failed connection was said as gh failing to read the pull request: $out"; else pass; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$RESET" "$RESET" "$RESET")
out=$(GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "lost the connection to GitHub 3 times reading whether PR #7 contains the current tip of its base branch"; then pass; else fail "#1728 a compare whose connection was lost every try was not refused as the connection lost: $out"; fi
if holds "$out" "comparison of the two did not answer"; then fail "#1728 a lost connection was said as GitHub's comparison not answering: $out"; else pass; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$DIAL" "$DIAL" "$DIAL")
out=$(GH_RUNS_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "could not connect to GitHub 3 times reading which workflow runs GitHub has"; then pass; else fail "#1728 a runs read whose network failed every try was not refused as the connection: $out"; fi
rm -f "$f"

echo "block-red-merge: asked by merge-when-ready.sh, it takes the helper's read budget (claude-config#1615)"
# Asked by merge-when-ready.sh it runs under no harness timeout, so the helper names a longer budget: a
# retry 20 seconds out is refused inside this gate's own 12 and made inside the helper's, settings the
# test chooses, not a measurement. A read that never answers still refuses either way. These cases
# unset the suite's budget, so the gate's default and the helper's setting are what they read; the
# helper's is 3600 here so that only the default, never the speed of the Mac, decides (#3220).
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$RESET")
out=$(unset BRM_READ_BUDGET_SECONDS; BRM_READ_RETRY_SECONDS=20 GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && [ "$(sleeps)" = 0 ]; then pass; else fail "#1615 a retry past the gate's own budget was made ($(sleeps) waits): $out"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$RESET")
out=$(unset BRM_READ_BUDGET_SECONDS; MT_GATE_READ_BUDGET_SECONDS=3600 BRM_READ_RETRY_SECONDS=20 GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "#1615 a retry inside the helper's budget was not made: $out"; else pass; fi
if [ "$(sleeps)" = 1 ]; then pass; else fail "#1615 the retry inside the helper's budget was not waited for once ($(sleeps) waits)"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
out=$(unset BRM_READ_BUDGET_SECONDS; MT_GATE_READ_BUDGET_SECONDS=3600 BRM_READ_RETRY_SECONDS=20 GH_COMPARE_FAIL=1 run_hook "$dir" "$PINNED")
if denied "$out"; then pass; else fail "#1615 a compare that never answered was allowed inside the helper's budget: $out"; fi
rm -rf "$dir"

echo "block-red-merge: a red merge in every command position is refused (#1040)"
# The merge reader took the first three words of each command, so a merge behind then, {, ! or rtk was
# no merge and this gate stood aside on a red pull request.
dir=$(make_repo without-tool "$RED")
for c in "if true; then gh pr merge 7 --squash; fi" "{ gh pr merge 7 --squash; }" "rtk gh pr merge 7 --squash" \
         "while false; do gh pr merge 7 --squash; done" "( GH_TOKEN=x gh pr merge 7 --squash )"; do
  out=$(run_hook "$dir" "$c")
  if denied "$out" && holds "$out" "is not green"; then pass; else fail "#1040 a red merge written as [$c] was not refused as red: $out"; fi
done
rm -rf "$dir"

echo "block-red-merge: a --repo merge's reads of that repository are asked again too (#1096)"

# The two reads of a foreign repository's files (its merge tool, its workflows) were left one shot by
# #1081: mt_remote_path answered only present, absent or unknown, so a dropped connection refused the
# merge with nothing asked again. They now go through the same retry, on the same transient classes,
# and a read that never answers still refuses, naming what gh said.
SLOW='Get "https://api.github.com/repos/other/repo/contents/tools/wait_for_checks.py": net/http: TLS handshake timeout'
two_repos SUCCESS
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$SLOW")
out=$(GH_API_FAILS="$f" run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out"; then fail "#1096 a merge tool probe that timed out once refused a green merge: $out"; else pass; fi
if [ "$(sleeps)" = 1 ]; then pass; else fail "#1096 the merge tool probe was not asked again after one wait ($(sleeps) waits)"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW")
out=$(GH_API_FAILS="$f" run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out" && says "$out" "could not tell whether other/repo" && holds "$out" "TLS handshake timeout"; then pass
else fail "#1096 a merge tool probe that never answered did not refuse naming what gh said: $out"; fi
if [ "$(sleeps)" = 2 ]; then pass; else fail "#1096 a probe that kept failing was not tried three times in all ($(sleeps) waits)"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "gh: Resource not accessible by integration (HTTP 403)")
out=$(GH_API_FAILS="$f" run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out" && holds "$out" "HTTP 403"; then pass; else fail "#1096 a probe GitHub refused was not refused naming GitHub's answer: $out"; fi
if [ "$(sleeps)" = 0 ]; then pass; else fail "#1096 a refusal (403) of the probe was asked again ($(sleeps) waits)"; fi
rm -f "$f"
# A probe whose sign in is refused every time is asked again, then refuses in its own words, never
# falling through to an allow (#1615).
NOAUTH='gh: Requires authentication (HTTP 401)'
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$NOAUTH" "$NOAUTH" "$NOAUTH" "$NOAUTH" "$NOAUTH")
out=$(GH_API_FAILS="$f" run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out" && says "$out" "could not tell whether other/repo" && holds "$out" "GitHub refused the sign in 3 times"; then pass
else fail "#1615 a merge tool probe whose sign in was refused every time did not refuse as a refused sign in: $out"; fi
if [ "$(sleeps)" = 2 ]; then pass; else fail "#1615 the refused probe was not tried three times in all ($(sleeps) waits)"; fi
rm -f "$f"
# And one whose network to GitHub failed every try says that, never that GitHub did not answer (#1728).
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$DIAL" "$DIAL" "$DIAL" "$DIAL" "$DIAL")
out=$(GH_API_FAILS="$f" run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out" && says "$out" "could not tell whether other/repo" && holds "$out" "could not connect to GitHub 3 times"; then pass
else fail "#1728 a merge tool probe whose network failed every time did not refuse as the connection: $out"; fi
if holds "$out" "GitHub did not answer that question"; then fail "#1728 a failed connection was said as GitHub not answering: $out"; else pass; fi
rm -f "$f"
rm -rf "$dir"
# The workflows probe, asked when the pull request has no checks at all. The tool rule is skipped so
# the only probe is this one.
two_repos none
: > "$BRM_SLEEP_LOG"
f=$(fails_file "gh: Server Error (HTTP 502)")
out=$(GH_API_FAILS="$f" run_hook "$dir" "SKIP_MERGE_TOOL=1 gh pr merge 7 --repo other/repo --squash")
if denied "$out"; then fail "#1096 a workflows probe that failed once with a 502 refused the merge: $out"; else pass; fi
if [ "$(sleeps)" = 1 ]; then pass; else fail "#1096 the workflows probe was not asked again after one wait ($(sleeps) waits)"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "gh: Server Error (HTTP 502)" "gh: Server Error (HTTP 502)" "gh: Server Error (HTTP 502)")
out=$(GH_API_FAILS="$f" run_hook "$dir" "SKIP_MERGE_TOOL=1 gh pr merge 7 --repo other/repo --squash")
if denied "$out" && says "$out" "did not answer whether other/repo has any workflows" && holds "$out" "HTTP 502"; then pass
else fail "#1096 a workflows probe that never answered did not refuse naming what gh said: $out"; fi
if [ "$(sleeps)" = 2 ]; then pass; else fail "#1096 the workflows probe was not tried three times in all ($(sleeps) waits)"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$DIAL" "$DIAL" "$DIAL")
out=$(GH_API_FAILS="$f" run_hook "$dir" "SKIP_MERGE_TOOL=1 gh pr merge 7 --repo other/repo --squash")
if denied "$out" && holds "$out" "could not connect to GitHub 3 times reading whether other/repo has any workflows"; then pass
else fail "#1728 a workflows probe whose network failed every time did not refuse as the connection: $out"; fi
rm -f "$f"
rm -rf "$dir"
unset FIXTURE GH_CALL_LOG
rm -f "$BRM_SLEEP_LOG"; unset BRM_SLEEP_LOG

echo "block-red-merge: a merge through the GitHub API is judged as gh pr merge is (claude-config#1181)"

# Before #1181 every one of these walked past this gate unjudged: the recogniser did not know the
# routes, and the hook was registered behind an `if` of Bash(gh pr merge*), so Claude Code never ran
# it for them at all. The routes are the ones the overnight judge in the scope-modes mod refuses.
REST="gh api -X PUT repos/other/repo/pulls/7/merge -f merge_method=squash"
GQL_MUT() {  # $1 = the mutation's field, $2 = extra input ; a GraphQL merge of node PR_x
  printf "gh api graphql -f query='mutation { %s(input: {pullRequestId: \"PR_x\"%s}) { clientMutationId } }'" "$1" "$2"
}
NODE_OTHER='{"data":{"node":{"__typename":"PullRequest","number":7,"repository":{"nameWithOwner":"other/repo"}}}}'

two_repos SUCCESS
out=$(run_hook "$dir" "$REST -f sha=$HEAD_SHA")
if denied "$out"; then fail "#1181 a green REST merge pinned to its head was refused: $out"; else pass; fi
if asked_about "pr view 7 --repo other/repo"; then pass; else fail "#1181 a REST merge did not make the gate read the pull request its endpoint names: $(cat "$GH_CALL_LOG")"; fi
rm -rf "$dir"

two_repos FAILURE
out=$(run_hook "$dir" "$REST -f sha=$HEAD_SHA")
if denied "$out" && holds "$out" "is not green: tests=FAILURE"; then pass; else fail "#1181 a red REST merge was not refused as red: $out"; fi
out=$(run_hook "$dir" "gh api --method=put /repos/other/repo/pulls/7/merge -f sha=$HEAD_SHA")
if denied "$out" && holds "$out" "is not green"; then pass; else fail "#1181 a red REST merge spelled --method=put with a leading slash was not refused: $out"; fi
out=$(run_hook "$dir" "rtk gh api -XPUT repos/other/repo/pulls/7/merge -f sha=$HEAD_SHA")
if denied "$out" && holds "$out" "is not green"; then pass; else fail "#1181 a red REST merge behind rtk was not refused: $out"; fi
rm -rf "$dir"

# The pin, in the API's own words: unpinned is refused with the parameter to add, and a pin to
# another commit is refused as worse than none.
two_repos SUCCESS
out=$(run_hook "$dir" "$REST")
if denied "$out" && holds "$out" "-f sha=$HEAD_SHA"; then pass; else fail "#1181 an unpinned REST merge was not told to add -f sha=: $out"; fi
out=$(run_hook "$dir" "$REST -f sha=0000000000000000000000000000000000000000")
if denied "$out" && holds "$out" "pins 0000000000000000000000000000000000000000"; then pass; else fail "#1181 a REST merge pinned to another commit was not refused: $out"; fi
rm -rf "$dir"

# GraphQL: the node is asked of GitHub, and the pull request it is judged as the one GitHub names.
two_repos SUCCESS
out=$(GH_NODE_JSON="$NODE_OTHER" run_hook "$dir" "$(GQL_MUT mergePullRequest ", expectedHeadOid: \"$HEAD_SHA\"")")
if denied "$out"; then fail "#1181 a green GraphQL merge pinned to its head was refused: $out"; else pass; fi
if asked_about "pr view 7 --repo other/repo"; then pass; else fail "#1181 a GraphQL merge did not make the gate read the pull request its node is: $(cat "$GH_CALL_LOG")"; fi
out=$(GH_NODE_JSON="$NODE_OTHER" run_hook "$dir" "$(GQL_MUT mergePullRequest "")")
if denied "$out" && holds "$out" "expectedHeadOid" && holds "$out" "$HEAD_SHA"; then pass; else fail "#1181 an unpinned GraphQL merge was not told to add expectedHeadOid: $out"; fi
rm -rf "$dir"
two_repos FAILURE
for field in mergePullRequest enablePullRequestAutoMerge enqueuePullRequest; do
  out=$(GH_NODE_JSON="$NODE_OTHER" run_hook "$dir" "$(GQL_MUT "$field" ", expectedHeadOid: \"$HEAD_SHA\"")")
  if denied "$out" && holds "$out" "is not green"; then pass; else fail "#1181 a red pull request merged by $field was not refused as red: $out"; fi
done
rm -rf "$dir"

# THE FAILURE PATH: a node GitHub cannot resolve is refused by name, never judged as the current
# branch's pull request.
two_repos SUCCESS
out=$(GH_NODE_FAIL="gh: Could not resolve to a node with the global id of 'PR_x'" run_hook "$dir" "$(GQL_MUT mergePullRequest "")")
if denied "$out" && holds "$out" "GitHub could not say which pull request that is"; then pass; else fail "#1181 a GraphQL merge whose node cannot be resolved was not refused by name: $out"; fi
if asked_about "pr view"; then fail "#1181 a node that could not be resolved was judged as some pull request anyway: $(cat "$GH_CALL_LOG")"; else pass; fi
out=$(run_hook "$dir" "gh api graphql -F query=@merge.graphql")
if denied "$out" && holds "$out" "@merge.graphql"; then pass; else fail "#1181 a GraphQL document read from a file was not refused: $out"; fi
rm -rf "$dir"

# Calls that are not merges pass untouched: a GET of the same endpoint, another PUT, a query.
two_repos FAILURE
: > "$GH_CALL_LOG"
for c in "gh api repos/other/repo/pulls/7/merge" "gh api -X GET repos/other/repo/pulls/7/merge" \
         "gh api -X PUT repos/other/repo/pulls/7 -f title=merge" \
         "gh api graphql -f query='query { repository(owner: \"other\", name: \"repo\") { pullRequest(number: 7) { mergeable } } }'"; do
  out=$(run_hook "$dir" "$c")
  if [ -z "$out" ]; then pass; else fail "#1181 a gh api call that merges nothing was not let through untouched [$c]: $out"; fi
done
if [ -s "$GH_CALL_LOG" ]; then fail "#1181 a gh api call that merges nothing made the gate ask GitHub: $(cat "$GH_CALL_LOG")"; else pass; fi
rm -rf "$dir"

# Behind a word that only runs the command after it (env and its settings, sudo and its options, rtk):
# before #1181 `env GH_TOKEN=x gh pr merge` and `sudo gh pr merge` were commands named env and sudo here.
two_repos FAILURE
for c in "env GH_TOKEN=x gh pr merge 7 --repo other/repo $PIN" "env -u GH_HOST GH_TOKEN=x gh pr merge 7 --repo other/repo $PIN" \
         "sudo -u dan -E gh pr merge 7 --repo other/repo $PIN" \
         "sudo env GH_TOKEN=x rtk gh api -X PUT repos/other/repo/pulls/7/merge -f sha=$HEAD_SHA"; do
  out=$(run_hook "$dir" "$c")
  if denied "$out" && holds "$out" "is not green"; then pass; else fail "#1181 a red merge behind a runner was not refused as red [$c]: $out"; fi
done
rm -rf "$dir"
two_repos SUCCESS
out=$(run_hook "$dir" "env GH_TOKEN=x gh pr merge 7 --repo other/repo $PIN")
if denied "$out"; then fail "#1181 a green merge behind env, pinned to its head, was refused: $out"; else pass; fi
out=$(run_hook "$dir" "sudo gh pr merge 7 --repo other/repo --squash")
if denied "$out" && holds "$out" "--match-head-commit $HEAD_SHA"; then pass; else fail "#1181 an unpinned merge behind sudo was not told to pin: $out"; fi
rm -rf "$dir"

# A repo carrying a commit pinned merge tool refuses the API as it refuses gh pr merge, by name.
dir=$(make_repo with-tool "$GREEN")
out=$(run_hook "$dir" "gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge' -f sha=$HEAD_SHA")
if denied "$out" && holds "$out" "not through the GitHub API"; then pass; else fail "#1181 an API merge in a repo with its own merge tool was not refused for the tool: $out"; fi
rm -rf "$dir"

echo "block-red-merge: a repository flag in front of the subcommand (claude-config#1186)"

# gh reads `gh -R other/repo pr merge 7` as a merge in other/repo; before #1186 this gate did not see
# a merge in it at all, so a red pull request merged with the flag in front was let through unjudged.
two_repos FAILURE
for c in "gh -R other/repo pr merge 7 $PIN" "gh --repo=other/repo pr merge 7 $PIN" "rtk gh -Rother/repo pr merge 7 $PIN" \
         "gh pr -R other/repo merge 7 $PIN" "gh -R other/repo api -X PUT 'repos/{owner}/{repo}/pulls/7/merge' -f sha=$HEAD_SHA"; do
  : > "$GH_CALL_LOG"
  out=$(run_hook "$dir" "$c")
  if denied "$out" && holds "$out" "is not green"; then pass; else fail "#1186 a red merge with the repository flag in front was not refused as red [$c]: $out"; fi
  if asked_about "pr view 7 --repo other/repo"; then pass; else fail "#1186 the gate did not read the pull request in the repository the flag names [$c]: $(cat "$GH_CALL_LOG")"; fi
done
rm -rf "$dir"
two_repos SUCCESS
out=$(run_hook "$dir" "gh -R other/repo pr merge 7 $PIN")
if denied "$out"; then fail "#1186 a green merge with the repository flag in front, pinned to its head, was refused: $out"; else pass; fi
out=$(run_hook "$dir" "gh -R other/repo pr merge 7 --squash")
if denied "$out" && holds "$out" "--match-head-commit $HEAD_SHA"; then pass; else fail "#1186 an unpinned merge with the repository flag in front was not told to pin: $out"; fi
rm -rf "$dir"

# THE FAILURE PATH: a repository flag gh cannot read is refused by name, and no pull request is read
# in its place, the checkout's least of all.
two_repos SUCCESS
: > "$GH_CALL_LOG"
out=$(run_hook "$dir" "gh -R nonsense pr merge 7 $PIN")
if denied "$out" && holds "$out" 'as \"nonsense\"' && holds "$out" 'owner/name'; then pass; else fail "#1186 a merge naming the repository nonsense was not refused by name: $out"; fi
if asked_about "pr view"; then fail "#1186 a merge naming an unreadable repository was judged as some pull request anyway: $(cat "$GH_CALL_LOG")"; else pass; fi
rm -rf "$dir"
unset FIXTURE GH_CALL_LOG

# claude-config#4604: the verdicts are read through lib/merge-read.sh's mt_check_verdicts, and this
# gate runs without -e, so a verdict read that yields nothing must refuse rather than read as green.
# Each case below holds one failed check, which the gate refuses when it can read it.
echo "block-red-merge: a verdict read that yields nothing refuses, never passes as green (#4604)"
ONE_FAILED_TEST=$(rollup_of "$(run_json tests test COMPLETED FAILURE "$T1")")
dir=$(make_repo without-tool "$ONE_FAILED_TEST")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out"; then pass; else fail "#4604 control: one failed check was not refused as red: $out"; fi

# A lib/merge-read.sh from before mt_check_verdicts existed, beside this gate: the sync can write
# the gate before the lib. The copy keeps every other function, so only the missing one differs.
stale="$(mktemp -d)"
cp "$HOOK" "$stale/block-red-merge.sh"; cp -RL "${HOOK%/*}/lib" "$stale/lib"
python3 - "$stale/lib/merge-read.sh" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
assert s.count("mt_check_verdicts() {") == 1
open(p, "w").write(s.replace("mt_check_verdicts() {", "mt_check_verdicts_not_yet_written() {"))
PY
out="$(printf '{"tool_input":{"command":"gh pr merge 7 --squash --match-head-commit %s"},"cwd":"%s"}' "$HEAD_SHA" "$dir/repo" \
  | (cd "$dir/repo" && PATH="$dir/bin:$PATH" bash "$stale/block-red-merge.sh" 2>&1))"; rc=$?
if [ "$rc" -eq 2 ] && holds "$out" "mt_check_verdicts"; then pass; else
  fail "#4604 the gate beside a lib/merge-read.sh without mt_check_verdicts did not refuse naming it (exit $rc): $out"; fi
rm -rf "$stale"

# jq failing on the verdicts read alone: a jq that refuses the program reading them and runs every
# other program as the real one does.
jqfail="$dir/jq-fails-verdicts"; mkdir -p "$jqfail"
printf '#!/usr/bin/env bash\ncase "$*" in *"def dated"*) echo "jq: error: simulated" >&2; exit 5 ;; esac\nexec %s "$@"\n' "$(command -v jq)" > "$jqfail/jq"
chmod +x "$jqfail/jq"
out="$(printf '{"tool_input":{"command":"gh pr merge 7 --squash --match-head-commit %s"},"cwd":"%s"}' "$HEAD_SHA" "$dir/repo" \
  | (cd "$dir/repo" && PATH="$jqfail:$dir/bin:$PATH" bash "$HOOK" 2>/dev/null))"
if denied "$out" && says "$out" "could not read"; then pass; else
  fail "#4604 the gate did not refuse when its verdict read failed: $out"; fi
rm -rf "$dir"

echo "block-red-merge: a branch under merge-line/ is never merged (#4770)"

# The merge line keeps the code it tests ahead of its turn on branches under merge-line/, which hold
# other pull requests' code combined. A pull request from one is refused however green it is, and
# merge-when-ready.sh refuses the same at its first look.
with_branch() {  # $1 = a view, $2 = the pull request's branch ; prints the view naming that branch
  printf '%s' "$1" | jq -c --arg b "$2" '. + {headRefName: $b}'
}
dir=$(make_repo without-tool "$(with_branch "$GREEN" merge-line/7-on-6)")
view_log="$dir/view-log"
out="$(GH_VIEW_LOG="$view_log" run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"
if denied "$out"; then pass; else
  fail "#4770 a green, pinned pull request whose branch is under merge-line/ was allowed: $out"; fi
if holds "$out" "merge-line/7-on-6" && says "$out" "never merged"; then pass; else
  fail "#4770 the refusal does not name the branch and say why: $out"; fi
# The branch comes from the same read as the checks and the head, so it is asked for there: gh
# prints only the fields a view names.
if grep -q -- '--json [^ ]*headRefName' "$view_log" 2>/dev/null; then pass; else
  fail "#4770 the gate's read of the pull request does not ask for its branch: $(cat "$view_log" 2>/dev/null)"; fi
if [ "$(grep -c . "$view_log" 2>/dev/null)" = 1 ]; then pass; else
  fail "#4770 the branch cost a read of its own: $(cat "$view_log" 2>/dev/null)"; fi
rm -rf "$dir"

# The control: the same green pull request from an ordinary branch merges, and so does one whose
# branch only holds the words further in.
for branch in feat/x feat/merge-line/x merge-lines/x; do
  dir=$(make_repo without-tool "$(with_branch "$GREEN" "$branch")")
  out="$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"
  if denied "$out"; then
    fail "#4770 a green, pinned pull request from $branch was blocked: $out"
  else pass; fi
  rm -rf "$dir"
done

echo "block-red-merge: the merge-line/ refusal holds under ALLOW_RED_MERGE=1 (#4839)"

# The override answers the rules about a pull request's checks, and this refusal is not one of them.
# Each case is a red pull request merged unpinned, which only the override lets through.
OVER="ALLOW_RED_MERGE=1 gh pr merge 7 --squash"
dir=$(make_repo without-tool "$(with_branch "$RED" merge-line/7-on-6)")
out="$(run_hook "$dir" "$OVER")"
if denied "$out" && holds "$out" "merge-line/7-on-6" && says "$out" "never merged"; then pass; else
  fail "#4839 under the override a pull request whose branch is under merge-line/ was not refused, naming it: $out"; fi
if holds "$out" "ALLOW_RED_MERGE"; then
  fail "#4839 the refusal under the override offers an override, and that rule has none: $out"
else pass; fi
# Through the GitHub API, the override in front: the same refusal.
out="$(run_hook "$dir" "ALLOW_RED_MERGE=1 gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge' -f merge_method=squash")"
if denied "$out" && holds "$out" "merge-line/7-on-6"; then pass; else
  fail "#4839 under the override a merge through the GitHub API of a merge-line/ branch was not refused: $out"; fi
rm -rf "$dir"

# The control: the override still lets a red pull request from any other branch through, one
# whose name only holds the words further in included. Its merge pins the head, since the override
# lifts the rules about the checks and not the pin (claude-config#4867).
OVER_PINNED="$OVER --match-head-commit $HEAD_SHA"
for branch in feat/x feat/merge-line/x merge-lines/x; do
  dir=$(make_repo without-tool "$(with_branch "$RED" "$branch")")
  out="$(run_hook "$dir" "$OVER_PINNED")"
  if denied "$out"; then
    fail "#4839 the override no longer lets a red pull request from $branch through: $out"
  else pass; fi
  rm -rf "$dir"
done
# And one with no checks at all that conflicts, which the gate refuses without the override.
dir=$(make_repo with-ci "$(with_branch "$NONE_CONFLICTING" feat/x | jq -c --arg sha "$HEAD_SHA" '. + {headRefOid: $sha}')")
if denied "$(run_hook "$dir" "$OVER_PINNED")"; then
  fail "#4839 the override no longer lets a pull request with no checks through"
else pass; fi
rm -rf "$dir"

# In a repository that merges through its own tool, that rule holds under the override as it does
# without it (claude-config#4867), so a branch under merge-line/ is refused there twice over: by
# the tool's rule, which is asked first, and once that rule's own word lifts it, for its branch.
dir=$(make_repo with-tool "$(with_branch "$RED" merge-line/7-on-6)")
out="$(run_hook "$dir" "$OVER")"
if denied "$out" && holds "$out" "SKIP_MERGE_TOOL=1"; then pass; else
  fail "#4867 under the override, in a repository with its own merge tool, a plain merge was not refused by the tool's rule: $out"; fi
out="$(run_hook "$dir" "SKIP_MERGE_TOOL=1 $OVER")"
if denied "$out" && holds "$out" "merge-line/7-on-6" && says "$out" "never merged"; then pass; else
  fail "#4839 under the override, in a repository with its own merge tool, a merge-line/ branch was not refused for being one: $out"; fi
rm -rf "$dir"

# Three refusals that are not about the checks either hold under the override, each made before
# any branch is read: a command merging two pull requests, a merge through the GitHub API that
# nothing can name, and a folder holding more than one checkout. Let through there, a branch under
# merge-line/ would be merged with nobody having read it.
dir=$(make_repo without-tool "$(with_branch "$RED" merge-line/7-on-6)")
out="$(run_hook "$dir" "ALLOW_RED_MERGE=1 gh pr merge 5 --squash && gh pr merge 7 --squash")"
if denied "$out" && says "$out" "more than one pull request"; then pass; else
  fail "#4839 under the override a command merging two pull requests was not refused: $out"; fi
out="$(run_hook "$dir" "ALLOW_RED_MERGE=1 gh api graphql -F query=@merge.graphql")"
if denied "$out" && holds "$out" "@merge.graphql"; then pass; else
  fail "#4839 under the override a merge through the GitHub API that nothing can name was not refused: $out"; fi
mkdir -p "$dir/other/.git"
out="$(run_hook_above "$dir" "$OVER")"
if denied "$out" && holds "$out" "$dir/repo" && holds "$out" "$dir/other"; then pass; else
  fail "#4839 under the override a merge run above two checkouts was not refused, naming both: $out"; fi
rm -rf "$dir"

# A pull request GitHub will not answer about is what the override is the stated remedy for, so a
# branch that could not be read is not refused: the read is asked again as every read is, and the
# merge is then let through with a notice saying the branch could not be checked. The time the
# override gives its reads is set past anything this suite spends, so the case counts tries.
# The notice names every rule the override does not lift that went unchecked (claude-config#4867):
# the one about merge-line/, the up to date rule and the commit pin.
unchecked() {  # $1 = the hook's stdout: a notice of the rules that could not be checked, and no refusal
  holds "$1" '"systemMessage"' && holds "$1" "merge-line/" && says "$1" "could not be checked" \
    && says "$1" "up to date rule" && says "$1" "commit pin" && ! denied "$1"
}
dir=$(make_repo without-tool "$(with_branch "$RED" merge-line/7-on-6)")
BRM_SLEEP_LOG="$(mktemp)"; export BRM_SLEEP_LOG
f=$(fails_file "$TLS" "$TLS" "$TLS" "$TLS" "$TLS")
out="$(GH_VIEW_FAILS="$f" BRM_OVERRIDE_READ_SECONDS=3600 run_hook "$dir" "$OVER" 2>/dev/null)"; rc=$?
if [ "$rc" -eq 0 ] && unchecked "$out"; then pass; else
  fail "#4839 under the override a pull request GitHub would not answer about was not let through with a notice that its branch could not be checked (rc=$rc): $out"; fi
if holds "$out" "TLS handshake timeout"; then pass; else
  fail "#4839 the notice does not say what GitHub answered: $out"; fi
if [ "$(sleeps)" = 2 ]; then pass; else fail "#4839 under the override the read of the branch was not tried three times in all ($(sleeps) waits)"; fi
rm -f "$f"
# One failure and then an answer: the refusal holds.
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$TLS")
out="$(GH_VIEW_FAILS="$f" BRM_OVERRIDE_READ_SECONDS=3600 run_hook "$dir" "$OVER")"
if denied "$out" && holds "$out" "merge-line/7-on-6"; then pass; else
  fail "#4839 under the override a read that failed once and then answered did not refuse the merge-line/ branch: $out"; fi
rm -f "$f" "$BRM_SLEEP_LOG"; unset BRM_SLEEP_LOG; rm -rf "$dir"
# A view that names no branch is not refused for this rule. Under the override the merge is let
# through with a notice that its branch could not be checked, once the rules that answer can be
# asked have been (claude-config#4867, whose section below holds those).
dir=$(make_repo without-tool "$RED")
out="$(run_hook "$dir" "$OVER_PINNED" 2>/dev/null)"; rc=$?
if [ "$rc" -eq 0 ] && ! denied "$out" && holds "$out" '"systemMessage"' && holds "$out" "merge-line/" && says "$out" "named no branch"; then pass; else
  fail "#4839 under the override a pull request whose view names no branch was not let through with a notice that its branch could not be checked (rc=$rc): $out"; fi
rm -rf "$dir"

# A gh THAT NEVER ANSWERS. The harness stops this hook at its timeout and blocks the call, so under
# the override every read is stopped first, with whatever it started, and the merge is let through
# with the same notice. Judged by state: the hook is back while gh is still holding (it never
# reached its last line), and nothing gh started is left running. The hold is a length only a hang
# reaches, and the override's reads are given 2 seconds in place of their default (the suite's
# setting, not measured).
GH_HOLD_SECONDS="${SUITE_HANG_SECONDS:-300}"
case "$GH_HOLD_SECONDS" in ''|*[!0-9]*) GH_HOLD_SECONDS=300 ;; esac
hang_gh() {  # $1 = a repo dir: its gh holds on every call, leaving its pid and its child's
  cat > "$1/bin/gh" <<EOF
#!/usr/bin/env bash
sleep $GH_HOLD_SECONDS &
printf '%s\n' "\$\$" "\$!" >> "$1/gh-held.pids"
wait
: > "$1/gh-ended"
EOF
  chmod +x "$1/bin/gh"
}
held_left() {  # $1 = a repo dir ; prints the pids its gh left running, and stops them
  local p left=""
  for p in $(cat "$1/gh-held.pids" 2>/dev/null); do
    if kill -0 "$p" 2>/dev/null; then left="$left $p"; kill -9 "$p" 2>/dev/null; fi
  done
  printf '%s' "$left"
}
# On a loaded Mac the 2 seconds (the suite's setting, not measured) can be spent before the hook
# reaches its first read (claude-config#5465): it then says gh was not asked, its own answer for a deadline already spent,
# and lets the merge through with the same notice. Such a run cannot show gh held, so the rows that
# judge the hold print a SUITE-PART-UNMEASURED line, never a pass, and the notice is judged against
# what the hook said. Anything else, gh neither held nor said not asked, is judged as before and fails.
BRM_SPENT="gh was not asked: the 2 seconds block-red-merge.sh gives its reads under ALLOW_RED_MERGE=1 were spent"
spent_unasked() {  # $1 = a repo dir, $2 = the hook's stdout ; true when gh was never started and the hook said why
  [ ! -s "$1/gh-held.pids" ] && holds "$2" "$BRM_SPENT"
}
judge_never_answers() {  # $1 = a repo dir, $2 = the hook's stdout, $3 = its exit code
  local dir="$1" out="$2" rc="$3" left
  if spent_unasked "$dir" "$out"; then
    echo "SUITE-PART-UNMEASURED #4839 the hook waiting on a gh that never answers and asking it once only, because under load the 2 seconds the override gives its reads were spent before gh was asked, which the hook said (#5465)"
    if [ "$rc" -eq 0 ] && unchecked "$out"; then pass; else
      fail "#4839 under the override, with the time for its reads spent before gh was asked, the merge was not let through with a notice saying so (rc=$rc): $out"; fi
  else
    if [ "$rc" -eq 0 ] && [ ! -e "$dir/gh-ended" ] && [ -s "$dir/gh-held.pids" ]; then pass; else
      fail "#4839 under the override the hook waited on a gh that never answers (rc=$rc, gh ended by itself: $([ -e "$dir/gh-ended" ] && echo yes || echo no)): $out"; fi
    if unchecked "$out" && says "$out" "did not answer"; then pass; else
      fail "#4839 under the override a branch that could not be read in time was not let through with a notice saying so: $out"; fi
    if [ "$(grep -c . "$dir/gh-held.pids" 2>/dev/null)" = 2 ]; then pass; else
      fail "#4839 once the time for the override's reads was spent, gh was asked again: $(grep -c . "$dir/gh-held.pids" 2>/dev/null) pids, two to a call"; fi
  fi
  left="$(held_left "$dir")"
  if [ -z "$left" ]; then pass; else fail "#4839 the gh that was stopped left processes running:$left"; fi
}
dir=$(make_repo without-tool "$(with_branch "$RED" merge-line/7-on-6)")
hang_gh "$dir"
out="$(BRM_OVERRIDE_READ_SECONDS=2 run_hook "$dir" "$OVER" 2>/dev/null)"; rc=$?
judge_never_answers "$dir" "$out" "$rc"
rm -rf "$dir"
# A merge through the GitHub API whose pull request GitHub never names ends inside the same time,
# and is refused as a merge nothing can name. Under load the time can be spent before gh is asked,
# judged as above; the refusal is judged either way.
judge_never_names() {  # $1 = a repo dir, $2 = the hook's stdout, $3 = its exit code
  local dir="$1" out="$2" rc="$3" left
  if spent_unasked "$dir" "$out"; then
    echo "SUITE-PART-UNMEASURED #4839 the hook waiting on a gh that never names an API merge's pull request, because under load the 2 seconds the override gives its reads were spent before gh was asked, which the hook said (#5465)"
  elif [ "$rc" -eq 0 ] && [ ! -e "$dir/gh-ended" ] && [ -s "$dir/gh-held.pids" ]; then pass; else
    fail "#4839 under the override the hook waited on a gh that never names an API merge's pull request (rc=$rc): $out"; fi
  if [ "$rc" -eq 0 ] && denied "$out" && holds "$out" "GitHub could not say which pull request that is"; then pass; else
    fail "#4839 under the override an API merge GitHub never named was not refused: $out"; fi
  left="$(held_left "$dir")"
  if [ -z "$left" ]; then pass; else fail "#4839 the gh that was stopped left processes running:$left"; fi
}
dir=$(make_repo without-tool "$(with_branch "$RED" merge-line/7-on-6)")
hang_gh "$dir"
out="$(BRM_OVERRIDE_READ_SECONDS=2 run_hook "$dir" "ALLOW_RED_MERGE=1 $(GQL_MUT mergePullRequest "")" 2>/dev/null)"; rc=$?
judge_never_names "$dir" "$out" "$rc"
rm -rf "$dir"
# The branch those rows take under load, forced: the hook's clock started past the 2 seconds (a
# setting, not measured), as a loaded Mac leaves it, takes the SUITE-PART-UNMEASURED line with no failure and no pass for the
# hold, so the rows cannot go red on load and cannot read as measured either.
forced_spent() {  # $1 = a label, $2 = the judge, $3 = the command
  local dir out rc judged
  dir=$(make_repo without-tool "$(with_branch "$RED" merge-line/7-on-6)")
  hang_gh "$dir"
  out="$(BASH_ENV="$(clock_at 2)" BRM_OVERRIDE_READ_SECONDS=2 run_hook "$dir" "$3" 2>/dev/null)"; rc=$?
  "$2" "$dir" "$out" "$rc" > "$dir/judged"
  judged="$(cat "$dir/judged")"
  case "$judged" in
    "SUITE-PART-UNMEASURED "*"were spent before gh was asked"*) case "$judged" in *FAIL*) fail "#5465 $1, forced to spend its time before gh was asked, failed: $judged" ;; *) pass ;; esac ;;
    *) fail "#5465 $1, forced to spend its time before gh was asked, did not say it was unmeasured: $judged (hook said: $out)" ;;
  esac
  rm -rf "$dir"
}
forced_spent "a gh that never answers" judge_never_answers "$OVER"
forced_spent "a gh that never names an API merge's pull request" judge_never_names "ALLOW_RED_MERGE=1 $(GQL_MUT mergePullRequest "")"
# The time the override's reads are given when nothing sets it is 25 seconds (a setting, not
# measured), inside the 30 the harness gives the hook. Read off the gate with its clock started far
# past that: no call to gh is made, and the notice names the time that was spent.
dir=$(make_repo without-tool "$(with_branch "$RED" merge-line/7-on-6)")
hang_gh "$dir"
out="$(BASH_ENV="$(clock_at 3600)" run_hook "$dir" "$OVER" 2>/dev/null)"; rc=$?
if [ "$rc" -eq 0 ] && unchecked "$out" && holds "$out" "the 25 seconds" && says "$out" "gh was not asked"; then pass; else
  fail "#4839 the override's reads are not given 25 seconds when nothing sets the time (rc=$rc): $out"; fi
if [ ! -e "$dir/gh-held.pids" ]; then pass; else
  fail "#4839 with the time for the override's reads spent before the first, gh was asked anyway"; fi
left="$(held_left "$dir")"
rm -rf "$dir"

# lib/bounded-run.sh reads its bound through lib/whole-number.sh, and without that it runs nothing
# and hands back its own complaint where gh's answer would be. A gate without the file says so and
# refuses, and under the override never passes that complaint off as what gh said.
T="$(mktemp -d)"
cp "$HOOK" "$T/block-red-merge.sh"; cp -RL "${HOOK%/*}/lib" "$T/lib"; rm -f "$T/lib/whole-number.sh"
dir=$(make_repo without-tool "$(with_branch "$RED" merge-line/7-on-6)")
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "gh pr merge 7 --squash" 2>&1)"; rc=$?
if [ "$rc" -eq 2 ] && holds "$out" "lib/whole-number.sh"; then pass; else
  fail "#4839 a gate without lib/whole-number.sh did not refuse a merge, naming the file (rc=$rc): $out"; fi
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "$OVER" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && ! holds "$out" "bounded-run:"; then pass; else
  fail "#4839 under the override a gate without lib/whole-number.sh gave lib/bounded-run.sh's complaint as gh's answer (rc=$rc): $out"; fi
rm -rf "$dir" "$T"

echo "block-red-merge: ALLOW_RED_MERGE=1 lifts the rules about the checks and no other (#4867)"

# The override used to end the gate right after the merge-line/ rule, so a merge that needed only
# its red check let past was also let through behind its base, unpinned, and around its
# repository's own merge tool: three rules that each have a word of their own.
# test-merge-override-scope.sh tries every word of this gate against every rule, alone and in
# pairs. These rows are about what the gate reads and says under the override. The time the
# override gives its reads is set past anything this suite spends.
export BRM_OVERRIDE_READ_SECONDS=3600
red_at="$(with_branch "$RED" feat/x)"
# The rules after the checks say a pull request is green where the checks were judged so. Under
# the override nothing judged them, so a refusal there must not say it.
claims_green() { says "$1" "is green" || says "$1" "reads green"; }

# Read, up to date and pinned: let through with nothing said, since nothing went unchecked. The
# comparison with the base was asked for, and the workflow runs, which only a rule about the
# checks reads, were not.
dir=$(make_repo without-tool "$red_at")
GH_RUNS_LOG="$dir/runs-log"; GH_COMPARE_LOG="$dir/compare-log"; export GH_RUNS_LOG GH_COMPARE_LOG
out="$(run_hook "$dir" "$OVER_PINNED" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass; else
  fail "#4867 under the override a red pull request, up to date and pinned, was not let through with nothing said (rc=$rc): $out"; fi
if [ "$(grep -c . "$GH_COMPARE_LOG" 2>/dev/null)" = 1 ]; then pass; else
  fail "#4867 under the override the head was not compared with its base once: $(cat "$GH_COMPARE_LOG" 2>/dev/null)"; fi
if [ ! -s "$GH_RUNS_LOG" ]; then pass; else
  fail "#4867 under the override the workflow runs were read, and no answer about them could change what the gate does: $(cat "$GH_RUNS_LOG")"; fi
unset GH_RUNS_LOG GH_COMPARE_LOG

# Unpinned: the pin refuses, naming its own word and the commit, and never calls the pull request
# green, which nothing here found it to be.
out="$(run_hook "$dir" "$OVER")"
if denied "$out" && holds "$out" "ALLOW_UNPINNED_MERGE=1" && holds "$out" "--match-head-commit $HEAD_SHA"; then pass; else
  fail "#4867 under the override an unpinned merge was not refused by the pin, naming its word and the commit to pin: $out"; fi
if claims_green "$out"; then fail "#4867 the pin's refusal under the override calls a red pull request green: $out"; else pass; fi
if holds "$out" "ALLOW_RED_MERGE=1"; then pass; else
  fail "#4867 the pin's refusal under the override does not say the override lifts no other rule: $out"; fi
out="$(run_hook "$dir" "$OVER --match-head-commit 0000000000000000000000000000000000000000")"
if denied "$out" && says "$out" "a different commit" && holds "$out" "ALLOW_UNPINNED_MERGE=1"; then pass; else
  fail "#4867 under the override a merge pinned to another commit was not refused by the pin: $out"; fi
if claims_green "$out"; then fail "#4867 the refusal of another commit's pin under the override calls a red pull request green: $out"; else pass; fi
out="$(run_hook "$dir" "ALLOW_UNPINNED_MERGE=1 $OVER" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass; else
  fail "#4867 the override and the pin's own word together did not let a red, unpinned merge through (rc=$rc): $out"; fi

# Behind its base: the up to date rule refuses, naming its own word and the distance.
out="$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "$OVER_PINNED")"
if denied "$out" && holds "$out" "ALLOW_BEHIND_MERGE=1" && holds "$out" "3 commits behind main"; then pass; else
  fail "#4867 under the override a pull request behind its base was not refused by the up to date rule: $out"; fi
if claims_green "$out"; then fail "#4867 the up to date refusal under the override calls a red pull request green: $out"; else pass; fi
out="$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "ALLOW_UNPINNED_MERGE=1 $OVER")"
if denied "$out" && holds "$out" "ALLOW_BEHIND_MERGE=1"; then pass; else
  fail "#4867 the override and the pin's word together let a pull request behind its base through: $out"; fi
out="$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "ALLOW_BEHIND_MERGE=1 $OVER_PINNED" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass; else
  fail "#4867 the override and the up to date rule's own word together did not let a red, behind, pinned merge through (rc=$rc): $out"; fi
# A comparison GitHub would not make is the up to date rule's to refuse. The pull request was
# read, so it is no pull request let through unread with a notice.
out="$(GH_COMPARE_FAIL=1 run_hook "$dir" "$OVER_PINNED" 2>/dev/null)"
if denied "$out" && holds "$out" "ALLOW_BEHIND_MERGE=1" && ! holds "$out" '"systemMessage"'; then pass; else
  fail "#4867 under the override a comparison GitHub would not make was not refused by the up to date rule: $out"; fi
rm -rf "$dir"

# A repository's own merge tool: its rule refuses, naming its own word and the tool's command.
dir=$(make_repo with-tool "$red_at")
out="$(run_hook "$dir" "$OVER_PINNED")"
if denied "$out" && holds "$out" "SKIP_MERGE_TOOL=1" && holds "$out" "wait_for_checks.py 7 --merge"; then pass; else
  fail "#4867 under the override a plain merge in a repository carrying its own merge tool was not refused by that rule: $out"; fi
out="$(run_hook "$dir" "SKIP_MERGE_TOOL=1 $OVER_PINNED" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass; else
  fail "#4867 the override and the tool rule's own word together did not let a red, pinned merge through (rc=$rc): $out"; fi
# A gate without the library that reads who is calling cannot tell the tool's own call from a
# typed one, so under the override the tool's rule refuses, where it used to be skipped. A
# repository carrying no tool has no use for the library, and the override still lets its merge by.
T="$(mktemp -d)"
cp "$HOOK" "$T/block-red-merge.sh"; cp -RL "${HOOK%/*}/lib" "$T/lib"; rm -f "$T/lib/merge-caller.sh"
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "$OVER_PINNED" 2>&1)"
if denied "$out" && holds "$out" "SKIP_MERGE_TOOL=1" && holds "$out" "lib/merge-caller.sh"; then pass; else
  fail "#4867 under the override a gate without lib/merge-caller.sh did not refuse a plain merge in a repository carrying its own merge tool, naming the file: $out"; fi
rm -rf "$dir"
dir=$(make_repo without-tool "$red_at")
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "$OVER_PINNED" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass; else
  fail "#4867 under the override a gate without lib/merge-caller.sh refused a merge in a repository that carries no merge tool (rc=$rc): $out"; fi
rm -rf "$dir" "$T"
# A repository named with --repo that carries the tool, and one GitHub will not say that about.
two_repos FAILURE
pr_json other/repo FAILURE | jq -c '. + {headRefName: "feat/x"}' > "$dir/prs/other_repo"
out="$(GH_API_BROKEN=1 run_hook "$dir" "ALLOW_RED_MERGE=1 gh pr merge 7 --repo other/repo $PIN" 2>/dev/null)"
if denied "$out" && says "$out" "could not tell whether other/repo" && holds "$out" "SKIP_MERGE_TOOL=1"; then pass; else
  fail "#4867 under the override a named repository GitHub would not say carries a merge tool was not refused by the tool's rule: $out"; fi
mkdir -p "$dir/remote/repos/other/repo/contents/tools"
: > "$dir/remote/repos/other/repo/contents/tools/wait_for_checks.py"
out="$(run_hook "$dir" "ALLOW_RED_MERGE=1 gh pr merge 7 --repo other/repo $PIN")"
if denied "$out" && holds "$out" "SKIP_MERGE_TOOL=1" && holds "$out" "wait_for_checks.py 7 --merge"; then pass; else
  fail "#4867 under the override a merge named by --repo skipped that repository's own merge tool: $out"; fi
out="$(run_hook "$dir" "SKIP_MERGE_TOOL=1 ALLOW_RED_MERGE=1 gh pr merge 7 --repo other/repo $PIN" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass; else
  fail "#4867 the override and the tool rule's own word together did not let a red, pinned merge named by --repo through (rc=$rc): $out"; fi
# That pull request not read at all: let through, and the notice names the tool's rule too,
# which for a named repository is asked only once the pull request is read.
out="$(GH_OFFLINE=1 run_hook "$dir" "ALLOW_RED_MERGE=1 gh pr merge 7 --repo other/repo $PIN" 2>/dev/null)"
if unchecked "$out" && holds "$out" "SKIP_MERGE_TOOL=1"; then pass; else
  fail "#4867 the notice for a pull request not read in a named repository does not name the merge tool's rule as unchecked: $out"; fi
rm -rf "$dir"

# A repository with nothing that could have judged the pull request leaves as it does without the
# override: there is no verdict, so nothing to have been earned against a base and nothing to pin.
dir=$(make_repo without-tool "$(with_branch "$NONE_CLEAN" feat/x)")
out="$(run_hook "$dir" "$OVER" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass; else
  fail "#4867 under the override a merge in a repository with no checks and no CI was not let through as it is without it (rc=$rc): $out"; fi
rm -rf "$dir"
# No checks where some were due is a refusal the override lifts, and the two rules after it are
# then asked. This view names no head commit, so each refuses in turn, under its own word.
dir=$(make_repo with-ci "$(with_branch "$NONE_CLEAN" feat/x)")
out="$(run_hook "$dir" "$OVER")"
if denied "$out" && holds "$out" "ALLOW_BEHIND_MERGE=1" && says "$out" "did not report its head commit"; then pass; else
  fail "#4867 under the override a pull request with no checks where some were due, and no head commit named, was not refused by the up to date rule: $out"; fi
out="$(run_hook "$dir" "ALLOW_BEHIND_MERGE=1 $OVER")"
if denied "$out" && holds "$out" "ALLOW_UNPINNED_MERGE=1" && says "$out" "did not report its head commit"; then pass; else
  fail "#4867 the override and the up to date rule's word together let a merge that cannot be pinned through: $out"; fi
if claims_green "$out"; then fail "#4867 the pin's refusal of a head nobody named calls a pull request with no checks green: $out"; else pass; fi
out="$(run_hook "$dir" "ALLOW_BEHIND_MERGE=1 ALLOW_UNPINNED_MERGE=1 $OVER" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass; else
  fail "#4867 the three words together did not let a pull request with no checks and no head commit named through (rc=$rc): $out"; fi
rm -rf "$dir"

# The notice for a pull request not read names each rule that went unchecked by the word that
# lifts it, and leaves out a rule whose own word is in the command, since that rule was not due.
# In a checkout the merge tool's rule is asked before the read, so it is not among them.
dir=$(make_repo without-tool "$red_at")
f=$(fails_file "$TLS" "$TLS" "$TLS" "$TLS" "$TLS")
out="$(GH_VIEW_FAILS="$f" run_hook "$dir" "$OVER" 2>/dev/null)"
if unchecked "$out" && holds "$out" "ALLOW_BEHIND_MERGE=1" && holds "$out" "ALLOW_UNPINNED_MERGE=1"; then pass; else
  fail "#4867 the notice for a pull request not read does not name the up to date rule and the commit pin by their words: $out"; fi
if holds "$out" "SKIP_MERGE_TOOL"; then
  fail "#4867 the notice names the merge tool's rule as unchecked in a checkout, where it was asked before the read: $out"
else pass; fi
rm -f "$f"; f=$(fails_file "$TLS" "$TLS" "$TLS" "$TLS" "$TLS")
out="$(GH_VIEW_FAILS="$f" run_hook "$dir" "ALLOW_BEHIND_MERGE=1 ALLOW_UNPINNED_MERGE=1 $OVER" 2>/dev/null)"
if holds "$out" '"systemMessage"' && holds "$out" "merge-line/" && ! denied "$out" && ! says "$out" "up to date rule" && ! says "$out" "commit pin"; then pass; else
  fail "#4867 the notice for a pull request not read names the up to date rule or the commit pin as unchecked when each rule's own word was given: $out"; fi
rm -f "$f"; rm -rf "$dir"

echo "block-red-merge: under ALLOW_RED_MERGE=1 the merge tool's rule is asked before a pull request is let through unread (#4867)"

# Four things stop the gate reading a pull request before it reaches the merge tool's rule: gh, jq
# or python3 missing, and lib/bounded-run.sh not loading. Under the override each lets the merge
# through unread. In a checkout the tool's rule reads only the folder and who is calling, so it is
# asked first, and the override alone does not lift it there.
bin_lacking() {  # $1 = a fixture dir, $2.. = the tools to leave out, gh among them ; prints a bin directory that holds ps
  local out p
  out="$(bin_without "$@")"
  p="$(command -v ps 2>/dev/null)"; [ -n "$p" ] && ln -s "$p" "$out/ps" 2>/dev/null
  for p in "${@:2}"; do [ "$p" != gh ] || rm -f "$out/gh"; done
  printf '%s' "$out"
}
tool_refused() {  # NOREAD_OUT and NOREAD_RC: refused by the merge tool's rule, as JSON or on stderr with exit 2
  { denied "$NOREAD_OUT" || [ "$NOREAD_RC" -eq 2 ]; } && ! holds "$NOREAD_OUT" '"systemMessage"' \
    && holds "$NOREAD_OUT" "SKIP_MERGE_TOOL=1" && holds "$NOREAD_OUT" "tools/wait_for_checks.py"
}
let_by_unread() { [ "$NOREAD_RC" -eq 0 ] && unchecked "$NOREAD_OUT"; }
names_tool_rule() { says "$1" "merge tool's rule"; }
for lacking in gh jq python3; do
  dir=$(make_repo with-tool "$red_at")
  bin="$(bin_lacking "$dir" "$lacking")"
  if PATH="$bin" bash -c 'command -v "$1" >/dev/null 2>&1' _ "$lacking"; then
    fail "#4867 control: the bare directory still reaches a $lacking, so the rows without it measure nothing"
  else pass; fi
  run_hook_on "$dir" "$bin" "$OVER_PINNED"
  if tool_refused; then pass; else
    fail "#4867 with $lacking missing, the override alone let a plain merge through in a checkout carrying its own merge tool (rc=$NOREAD_RC): $NOREAD_OUT"; fi
  run_hook_on "$dir" "$bin" "SKIP_MERGE_TOOL=1 $OVER_PINNED"
  if let_by_unread && ! names_tool_rule "$NOREAD_OUT"; then pass; else
    fail "#4867 with $lacking missing, the override and the tool rule's own word did not let the merge through with the notice of the rules left unchecked, the tool's rule not among them (rc=$NOREAD_RC): $NOREAD_OUT"; fi
  rm -rf "$dir"
  # A checkout carrying no tool is still let through unread. With python3 missing the gate cannot
  # read whether the command names another repository, so the tool's rule stays among the unknown.
  dir=$(make_repo without-tool "$red_at")
  bin="$(bin_lacking "$dir" "$lacking")"
  run_hook_on "$dir" "$bin" "$OVER_PINNED"
  if let_by_unread; then pass; else
    fail "#4867 with $lacking missing, the override did not let a merge through unread in a checkout carrying no merge tool (rc=$NOREAD_RC): $NOREAD_OUT"; fi
  if [ "$lacking" = python3 ]; then
    if names_tool_rule "$NOREAD_OUT"; then pass; else
      fail "#4867 with python3 missing the notice does not name the merge tool's rule, and nothing read whether the command names another repository: $NOREAD_OUT"; fi
  elif names_tool_rule "$NOREAD_OUT"; then
    fail "#4867 with $lacking missing the notice names the merge tool's rule as unchecked in a checkout that was read and carries none: $NOREAD_OUT"
  else pass; fi
  rm -rf "$dir"
done
# A merge naming another repository from a checkout that carries the tool: this folder's tool says
# nothing about it, and the other repository's is read from GitHub, so it stays among the unknown.
dir=$(make_repo with-tool "$red_at")
bin="$(bin_lacking "$dir" gh)"
run_hook_on "$dir" "$bin" "ALLOW_RED_MERGE=1 gh pr merge 7 --repo other/repo --squash --match-head-commit $HEAD_SHA"
if let_by_unread && names_tool_rule "$NOREAD_OUT"; then pass; else
  fail "#4867 with gh missing, a merge naming another repository was judged by this checkout's merge tool, or its notice left the tool's rule out (rc=$NOREAD_RC): $NOREAD_OUT"; fi
rm -rf "$dir"
# lib/bounded-run.sh not loading.
T="$(mktemp -d)"
cp "$HOOK" "$T/block-red-merge.sh"; cp -RL "${HOOK%/*}/lib" "$T/lib"; rm -f "$T/lib/bounded-run.sh"
dir=$(make_repo with-tool "$red_at")
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "$OVER_PINNED" 2>&1)"
if denied "$out" && holds "$out" "SKIP_MERGE_TOOL=1" && holds "$out" "wait_for_checks.py 7 --merge"; then pass; else
  fail "#4867 without lib/bounded-run.sh, the override alone let a plain merge through in a checkout carrying its own merge tool: $out"; fi
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "SKIP_MERGE_TOOL=1 $OVER_PINNED" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && unchecked "$out" && holds "$out" "lib/bounded-run.sh" && ! names_tool_rule "$out"; then pass; else
  fail "#4867 without lib/bounded-run.sh, the override and the tool rule's own word did not let the merge through with the notice (rc=$rc): $out"; fi
rm -rf "$dir" "$T"

echo "block-red-merge: every pass under ALLOW_RED_MERGE=1 of a command the gate could not read names the rules left unchecked (#4867)"

# Where the gate cannot read the command at all (a library that will not load, neither jq nor
# python3, a payload that is no call) the override lets it through, and no rule was asked: the
# notice names all four, each left out where its own word is in the payload.
all_unchecked() { unchecked "$1" && names_tool_rule "$1"; }
dir=$(make_repo with-tool "$red_at")
T="$(mktemp -d)"
cp "$HOOK" "$T/block-red-merge.sh"; cp -RL "${HOOK%/*}/lib" "$T/lib"; rm -f "$T/lib/merge-target.sh"
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "gh pr merge 7 --squash" 2>&1)"; rc=$?
if [ "$rc" -eq 2 ] && holds "$out" "lib/merge-target.sh"; then pass; else
  fail "#4867 control: a gate without lib/merge-target.sh did not refuse a merge, naming the file (rc=$rc): $out"; fi
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "$OVER_PINNED" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && all_unchecked "$out" && holds "$out" "lib/merge-target.sh"; then pass; else
  fail "#4867 under the override a gate without lib/merge-target.sh let the command through without naming the rules left unchecked (rc=$rc): $out"; fi
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "ALLOW_BEHIND_MERGE=1 ALLOW_UNPINNED_MERGE=1 SKIP_MERGE_TOOL=1 $OVER" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && holds "$out" '"systemMessage"' && holds "$out" "merge-line/" && ! says "$out" "up to date rule" && ! says "$out" "commit pin" && ! names_tool_rule "$out"; then pass; else
  fail "#4867 the notice of a command not read names a rule as unchecked whose own word is in the payload (rc=$rc): $out"; fi
rm -rf "$T"
# A lib/merge-read.sh older than the gate.
T="$(mktemp -d)"
cp "$HOOK" "$T/block-red-merge.sh"; cp -RL "${HOOK%/*}/lib" "$T/lib"
python3 - "$T/lib/merge-read.sh" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
assert s.count("mt_check_verdicts() {") == 1
open(p, "w").write(s.replace("mt_check_verdicts() {", "mt_check_verdicts_not_yet_written() {"))
PY
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "$OVER_PINNED" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && all_unchecked "$out" && holds "$out" "mt_check_verdicts"; then pass; else
  fail "#4867 under the override a gate beside a lib/merge-read.sh without mt_check_verdicts let the command through without naming the rules left unchecked (rc=$rc): $out"; fi
rm -rf "$T"
# Neither jq nor python3.
noread="$(bin_without "$dir" jq python3)"
run_hook_on "$dir" "$noread" "$OVER_PINNED"
if [ "$NOREAD_RC" -eq 0 ] && all_unchecked "$NOREAD_OUT" && says "$NOREAD_OUT" "jq" && says "$NOREAD_OUT" "python3"; then pass; else
  fail "#4867 under the override, with neither jq nor python3, the command was let through without naming the rules left unchecked (rc=$NOREAD_RC): $NOREAD_OUT"; fi
# A payload that is no call. One that names no merge, push or script run passes with nothing said,
# with the override in it or not, since the gate would not have refused it.
raw_hook() {  # $1 = the payload as sent ; sets NOREAD_OUT and NOREAD_RC
  NOREAD_OUT="$(printf '%s' "$1" | (cd "$dir/repo" && PATH="$dir/bin:$PATH" bash "$HOOK" 2>&1))"
  NOREAD_RC=$?
}
raw_hook 'this is not json: gh pr merge 7 --squash'
if [ "$NOREAD_RC" -eq 2 ] && holds "$NOREAD_OUT" "could not read its hook payload"; then pass; else
  fail "#4867 control: a payload that is not JSON and names a merge was not refused as one the gate could not read (rc=$NOREAD_RC): $NOREAD_OUT"; fi
raw_hook 'this is not json: ALLOW_RED_MERGE=1 gh pr merge 7 --squash'
if [ "$NOREAD_RC" -eq 0 ] && all_unchecked "$NOREAD_OUT" && says "$NOREAD_OUT" "could not be read as a call"; then pass; else
  fail "#4867 under the override a payload that is not JSON and names a merge was let through without naming the rules left unchecked (rc=$NOREAD_RC): $NOREAD_OUT"; fi
raw_hook 'this is not json: ALLOW_RED_MERGE=1 ls -la'
if [ "$NOREAD_RC" -eq 0 ] && [ -z "$NOREAD_OUT" ]; then pass; else
  fail "#4867 a payload that is not JSON, holds the override and names no merge was not passed with nothing said (rc=$NOREAD_RC): $NOREAD_OUT"; fi
rm -rf "$dir"

echo "block-red-merge: under ALLOW_RED_MERGE=1 an answer naming no branch still has its base and its pin asked (#4867)"

# gh answered, and named the head commit and the base but no branch. The rule about merge-line/
# cannot be asked of that answer; the up to date rule and the commit pin can, so they are, and
# the notice beside a merge they let by says only what was left unchecked.
dir=$(make_repo without-tool "$RED")
out="$(run_hook "$dir" "$OVER" 2>/dev/null)"
if denied "$out" && holds "$out" "ALLOW_UNPINNED_MERGE=1" && holds "$out" "$HEAD_SHA"; then pass; else
  fail "#4867 under the override an unpinned merge of a pull request whose view names its head commit and no branch was not refused by the commit pin: $out"; fi
out="$(GH_COMPARE_JSON='{"status":"diverged","ahead_by":1,"behind_by":3}' run_hook "$dir" "$OVER_PINNED" 2>/dev/null)"
if denied "$out" && holds "$out" "ALLOW_BEHIND_MERGE=1"; then pass; else
  fail "#4867 under the override a merge behind its base, of a pull request whose view names no branch, was not refused by the up to date rule: $out"; fi
out="$(run_hook "$dir" "$OVER_PINNED" 2>/dev/null)"; rc=$?
if [ "$rc" -eq 0 ] && ! denied "$out" && holds "$out" '"systemMessage"' && holds "$out" "merge-line/" && says "$out" "named no branch" \
   && ! says "$out" "up to date rule" && ! says "$out" "commit pin" && ! says "$out" "nothing here read the pull request"; then pass; else
  fail "#4867 under the override a pinned, up to date merge of a pull request whose view names no branch was not let through with a notice naming the rule about merge-line/ alone (rc=$rc): $out"; fi
# Without the override the same answer is judged as before, with nothing said about the branch.
rm -rf "$dir"
dir=$(make_repo without-tool "$GREEN")
out="$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass; else
  fail "#4867 control: without the override a green, pinned merge whose view names no branch was not let through with nothing said (rc=$rc): $out"; fi
rm -rf "$dir"
unset BRM_OVERRIDE_READ_SECONDS

echo "block-red-merge: where the merge line is on, a merge goes through merge-when-ready.sh (claude-config#5099)"
# The line's switch is this Mac's own record of it, ~/.claude/state/merge-line/<owner>/<repo>/switch,
# whose first line reads "last-clean on" while the line runs there. The folder is named from
# MWR_LINE_DIR only under HOOK_TESTS_RUNNING=1, and the helper's file from BRM_HELPER_FILE the same
# way, so a variable alone cannot point either elsewhere for a real merge (a program that also sets
# the marker in its gh call's environment still can, until #5108).
line_at() {  # $1 = the line's folder, $2 = on | off | none, $3 = the repository ; writes its switch
  mkdir -p "$1/$3"
  case "$2" in
    on) printf 'last-clean on\nfailed 0\n' > "$1/$3/switch" ;;
    off) printf 'last-clean off\nfailed 0\n' > "$1/$3/switch" ;;
    # The line keeps the last clean reading when the settings file is gone, and records that read.
    absent) printf 'last-clean on\nfailed 0\nlast-read absent 1797189208\n' > "$1/$3/switch" ;;
    none) rm -f "$1/$3/switch" ;;
  esac
}
LINE_MERGE="gh pr merge 7 --squash --match-head-commit $HEAD_SHA"
line_hook() {  # $1 = repo dir, $2 = command ; the hook with the line's folder at $1/line, under the test marker
  HOOK_TESTS_RUNNING=1 MWR_LINE_DIR="$1/line" HOME="$1/home" run_hook "$1" "$2"
}
dir=$(make_repo without-tool "$GREEN")
line_at "$dir/line" on acme/widget
out="$(line_hook "$dir" "$LINE_MERGE" 2>&1)"
if denied "$out" && says "$out" "merge line" && holds "$out" "bash ~/.claude/hooks/lib/merge-when-ready.sh 7 --repo acme/widget --squash" \
   && holds "$out" "SKIP_MERGE_LINE=1"; then pass; else
  fail "#5099 a green, pinned merge typed in a repository whose merge line is on was not refused with the helper command and the override word: $out"; fi
# The fake gh answers a contents read as a file found, so the API merge, which names its repository
# and so is read from GitHub, is taken to carry a merge tool: SKIP_MERGE_TOOL=1 leaves the line's rule
# alone to judge it, and shows that word does not lift it.
out="$(line_hook "$dir" "SKIP_MERGE_TOOL=1 gh api -X PUT repos/acme/widget/pulls/7/merge -f merge_method=squash -f sha=$HEAD_SHA" 2>&1)"
if denied "$out" && says "$out" "merge line"; then pass; else
  fail "#5099 a merge through the GitHub API in a repository whose merge line is on was not refused by the line's rule: $out"; fi
out="$(line_hook "$dir" "SKIP_MERGE_LINE=1 $LINE_MERGE" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && ! denied "$out"; then pass; else
  fail "#5099 the line rule's own word did not let a green, pinned merge through (rc=$rc): $out"; fi
out="$(line_hook "$dir" "SKIP_MERGE_LINE=1 gh pr merge 7 --squash" 2>&1)"
if denied "$out" && holds "$out" "ALLOW_UNPINNED_MERGE=1"; then pass; else
  fail "#5099 SKIP_MERGE_LINE=1 lifted the commit pin as well as its own rule: $out"; fi
out="$(line_hook "$dir" "bash ~/.claude/hooks/lib/merge-when-ready.sh 7 --repo acme/widget --squash --delete-branch" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && ! denied "$out"; then pass; else
  fail "#5099 typing the helper's own command in a repository whose merge line is on was refused (rc=$rc): $out"; fi
# Under ALLOW_RED_MERGE=1 the rule still holds, whether the pull request was read or not.
rm -rf "$dir"; dir=$(make_repo without-tool "$RED"); line_at "$dir/line" on acme/widget
out="$(line_hook "$dir" "ALLOW_RED_MERGE=1 $LINE_MERGE" 2>&1)"
if denied "$out" && says "$out" "merge line"; then pass; else
  fail "#5099 ALLOW_RED_MERGE=1 lifted the merge line's rule on a pull request it read: $out"; fi
rm -rf "$dir"; dir=$(make_repo without-tool ""); line_at "$dir/line" on acme/widget
printf 'gh: Not Found (HTTP 404)\n%.0s' 1 2 3 4 5 6 > "$dir/view-fails"
out="$(GH_VIEW_FAILS="$dir/view-fails" line_hook "$dir" "ALLOW_RED_MERGE=1 gh pr merge 7 --repo acme/widget --squash --match-head-commit $HEAD_SHA" 2>&1)"
if denied "$out" && says "$out" "merge line"; then pass; else
  fail "#5099 ALLOW_RED_MERGE=1 let a merge through unread past the merge line's rule: $out"; fi
# Off, absent, and switched off on the whole Mac: the rule asks nothing.
rm -rf "$dir"; dir=$(make_repo without-tool "$GREEN")
for state in off none absent; do
  line_at "$dir/line" "$state" acme/widget
  out="$(line_hook "$dir" "$LINE_MERGE" 2>&1)"; rc=$?
  if [ "$rc" -eq 0 ] && ! denied "$out"; then pass; else
    fail "#5099 a merge was refused by the line's rule where its switch is $state (rc=$rc): $out"; fi
done
line_at "$dir/line" on acme/widget; : > "$dir/line/OFF"
out="$(line_hook "$dir" "$LINE_MERGE" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && ! denied "$out"; then pass; else
  fail "#5099 a merge was refused by the line's rule while the line's OFF file stands (rc=$rc): $out"; fi
rm -f "$dir/line/OFF"
# Matched without regard to case, as GitHub names a repository.
rm -rf "$dir/line"; line_at "$dir/line" on Acme/Widget
out="$(line_hook "$dir" "$LINE_MERGE" 2>&1)"
if denied "$out" && says "$out" "merge line"; then pass; else
  fail "#5099 a switch kept under Acme/Widget was not read for the pull request in acme/widget: $out"; fi
rm -rf "$dir/line"; line_at "$dir/line" on acme/widget
# The helper's own call, told by the process it came through and by nothing it says.
printf '#!/usr/bin/env bash\ncd "$2/repo" && PATH="$2/bin:$PATH" bash "$3" < "$1"\n' > "$dir/fake-mwr.sh"
cp "$dir/fake-mwr.sh" "$dir/other-name.sh"
printf '{"tool_input":{"command":"%s"},"cwd":"%s"}' "$LINE_MERGE" "$dir/repo" > "$dir/payload.json"
out="$(HOOK_TESTS_RUNNING=1 MWR_LINE_DIR="$dir/line" HOME="$dir/home" BRM_HELPER_FILE="$dir/fake-mwr.sh" bash "$dir/fake-mwr.sh" "$dir/payload.json" "$dir" "$HOOK" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && ! denied "$out"; then pass; else
  fail "#5099 the merge made from under a run of the helper's file was refused by the line's rule (rc=$rc): $out"; fi
out="$(HOOK_TESTS_RUNNING=1 MWR_LINE_DIR="$dir/line" HOME="$dir/home" BRM_HELPER_FILE="$dir/fake-mwr.sh" bash "$dir/other-name.sh" "$dir/payload.json" "$dir" "$HOOK" 2>&1)"
if denied "$out" && says "$out" "merge line"; then pass; else
  fail "#5099 a copy of the helper under another name was taken for the helper: $out"; fi
# The seams are read only under the test marker: without it the line's folder is this HOME's own,
# and the helper is the one beside this hook.
line_at "$dir/home/.claude/state/merge-line" on acme/widget
out="$(env -u HOOK_TESTS_RUNNING MWR_LINE_DIR="$dir/elsewhere" HOME="$dir/home" BRM_HELPER_FILE="$dir/fake-mwr.sh" bash "$dir/fake-mwr.sh" "$dir/payload.json" "$dir" "$HOOK" 2>&1)"
if denied "$out" && says "$out" "merge line"; then pass; else
  fail "#5099 without the test marker MWR_LINE_DIR or BRM_HELPER_FILE was read, so a session could point either away for a real merge: $out"; fi
rm -rf "$dir"

echo "  $passed passed, $failed failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
