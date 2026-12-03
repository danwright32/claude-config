#!/usr/bin/env bash
# Tests for simplify-before-push.sh: a PreToolUse(Bash) gate that blocks a `git push` whose source
# changes carry a material, high-confidence simplification (dead/leftover code, or needless
# complexity with an obviously simpler form). Duplication is deliberately NOT its job: a separate
# gate (check-duplication.sh) owns that, and this one tells the judge to leave it alone, so the two
# never both fire on one copy (L613, L36).
#
# The judge is the local `claude` CLI, stubbed here exactly as test-require-tests-before-push.sh
# stubs it, so these drive the real hook as a subprocess with a JSON payload on stdin.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/simplify-before-push.sh"

pass=0
fail=0

# PATH without claude on it, so the hook's `command -v claude` check can be exercised in both
# directions (claude lives in ~/.local/bin, off this PATH).
PATH_NOCLAUDE="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"

STUB_DIR="$(mktemp -d)"
cat > "$STUB_DIR/claude" <<'STUB'
#!/usr/bin/env bash
if [ -n "${STUB_CLAUDE_STDIN:-}" ]; then cat > "$STUB_CLAUDE_STDIN"; else cat >/dev/null; fi
[ -n "${STUB_CLAUDE_ARGS:-}" ] && printf '%s\n' "$@" > "$STUB_CLAUDE_ARGS"
[ -n "${STUB_CLAUDE_OUT:-}" ] && printf '%s' "$STUB_CLAUDE_OUT"
exit "${STUB_CLAUDE_EXIT:-0}"
STUB
chmod +x "$STUB_DIR/claude"
PATH_STUB="$STUB_DIR:$PATH_NOCLAUDE"

TMPROOT="$(mktemp -d)"
cleanup() { rm -rf "$STUB_DIR" "$TMPROOT"; }
trap cleanup EXIT

# The gate records every push it reaches (claude-config#1075). Pointed at a throwaway ledger so a
# test push is never counted among real ones; LEDGER is what the record cases below read.
export PUSH_GATE_LEDGER_DIR="$TMPROOT/ledger"
LEDGER="$PUSH_GATE_LEDGER_DIR/push-gates.tsv"

# A scratch repo WITH a bare remote and a tracking branch. Without the upstream the hook has no
# merge base and silently allows everything (the test gate's trap 1).
mk_repo() {
  local root
  root="$(mktemp -d "$TMPROOT/repo.XXXXXX")"
  git init -q --bare "$root/origin.git"
  git init -q "$root/work"
  (
    cd "$root/work" || exit 1
    git config user.email t@example.com
    git config user.name tester
    git config commit.gpgsign false
    echo init > README.md
    git add README.md
    git commit -qm init
    git remote add origin "$root/origin.git"
    git push -qu origin HEAD
  ) >/dev/null 2>&1
  printf '%s' "$root/work"
}

CODE=0
ERR=""
run_hook() {   # <cwd> <command> [PATH]
  local cwd="$1" cmd="$2" usepath="${3:-$PATH_STUB}" payload errf
  errf="$(mktemp)"
  payload="$(HK_CMD="$cmd" HK_CWD="$cwd" python3 -c 'import json,os,sys
sys.stdout.write(json.dumps({"tool_input":{"command":os.environ["HK_CMD"]},"cwd":os.environ["HK_CWD"],"tool_use_id":os.environ.get("HK_ID","toolu_test")}))')"
  OUT="$(printf '%s' "$payload" | env PATH="$usepath" bash "$HOOK" 2>"$errf")"
  CODE=$?
  ERR="$(cat "$errf")"
  rm -f "$errf"
}

want_code() { if [ "$CODE" = "$1" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $2: expected exit $1, got $CODE"; fi; }
# A push the gate could not judge is let through with exit 0 and its notice as the systemMessage on
# stdout (claude-config#1912), where exit 1, its old channel, is what "onFailure": "block" refuses.
. "$DIR/lib/hook-notice.sh"
OUT=""
want_allowed_notice() {   # want_allowed_notice <desc> [ERE, default the gate's own DID NOT RUN]
  local why
  why="$(hook_notice_verdict "$OUT" "${2:-SIMPLIFY GATE DID NOT RUN}")"
  if [ "$CODE" = 0 ] && [ -z "$why" ]; then pass=$((pass+1));
  else fail=$((fail+1)); echo "FAIL: #1912 $1: expected exit 0 with the notice as a systemMessage, got exit $CODE. $why"; fi
}
# here-string, not printf | grep -q, to keep test-pipefail-shortcircuit.sh clean of a new site (L183).
want_stderr() { if grep -Eiq "$1" <<< "$ERR"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $2: stderr did not match /$1/. Got: [$ERR]"; fi; }
want_silent() { if [ -z "$ERR" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: expected NO stderr, got: [$ERR]"; fi; }

# Stage a source change, committed against the upstream.
seed_source() {   # $1 = repo
  (
    cd "$1" || exit 1
    mkdir -p lib
    printf 'import os\nimport sys\n\ndef area(w, h):\n    return w * h\n' > lib/calc.py
    git add lib/calc.py
    git commit -qm "add calc"
  ) >/dev/null 2>&1
}

# Verdicts the stub can return.
BLOCK_OUT='{"result":"{\"verdict\":\"block\",\"findings\":[{\"summary\":\"unused import sys in lib/calc.py\",\"kind\":\"unused\"}]}"}'
PASS_OUT='{"result":"{\"verdict\":\"pass\",\"findings\":[]}"}'
BLOCK_EMPTY_OUT='{"result":"{\"verdict\":\"block\",\"findings\":[]}"}'

# --- THE CANARY: a source change the judge blocks MUST block. --------------
# If this ever passes, the harness is lying and every "allowed" case below is void.
W="$(mk_repo)"; seed_source "$W"
STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
want_code 2 "canary: judge BLOCK must block"
want_stderr "unused import sys" "canary: the block names the finding"
want_stderr "SKIP_SIMPLIFY_CHECK=1" "canary: the block names the override"

# A local branch or tag named like a remote tracking reference does not move where the push starts
# (claude-config#3906). The branch's own source line is in a merge's resolution, under one later
# clean commit, and the judge refuses whatever it is shown; control is the same push with no such
# name, and every shape must answer as it does, where a push read as empty never asks the judge.
. "$DIR/lib/merged-main-fixture.sh"
. "$DIR/lib/shadowed-base-fixture.sh"
for shape in $SBF_SHAPES; do
  W="$(mmf_repo "$TMPROOT/s3906-$shape" conflict lib/main_side.py $'def main_side():\n    return 1\n' lib/shared.py $'import sys  # OWN_LINE_3906\n')"
  if mmf_built "$W" lib/main_side.py && sbf_apply "$W" "$shape"; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3906 $shape: fixture: one merge of main, and the short name resolving to HEAD apart from the reference in full"; fi
  JUDGE_IN="$TMPROOT/judge-stdin-3906-$shape"; rm -f "$JUDGE_IN"
  STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
  want_code 2 "#3906 $shape: the branch's own source change is still refused"
  if [ -f "$JUDGE_IN" ] && grep -q "OWN_LINE_3906" "$JUDGE_IN"; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3906 $shape: the judge was not shown the branch's own line (or never asked)"; fi
done

# A full name that no reference carries is not answered by a reference of another name
# (claude-config#3906). origin/HEAD points at refs/remotes/origin/gone, which nothing is named, and
# a branch, a tag or another reference whose own name ends in it sits on HEAD, which is what git
# answers that name with. The judge is still shown the branch's own line.
for kind in $SBF_FULL_NAMED; do
  W="$(mmf_repo "$TMPROOT/fn3906-$kind" conflict lib/main_side.py $'def main_side():\n    return 1\n' lib/shared.py $'import sys  # OWN_LINE_3906\n')"
  if mmf_built "$W" lib/main_side.py && sbf_apply "$W" control && sbf_default_lost "$W" gone && sbf_full_named "$W" "$kind" refs/remotes/origin/gone; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3906 full name, $kind: fixture: git must answer the name origin/HEAD points at with a reference on HEAD that is not named it"; fi
  JUDGE_IN="$TMPROOT/judge-stdin-fn3906-$kind"; rm -f "$JUDGE_IN"
  STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
  want_code 2 "#3906 full name, $kind: the branch's own source change is still refused"
  if [ -f "$JUDGE_IN" ] && grep -q "OWN_LINE_3906" "$JUDGE_IN"; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3906 full name, $kind: the judge was not shown the branch's own line (or never asked)"; fi
done
# The same in a repository that holds no remote tracking reference, asked about the remote's main.
for kind in $SBF_FULL_NAMED_LOCAL; do
  W="$(mmf_repo "$TMPROOT/fn3906-none-$kind" conflict lib/main_side.py $'def main_side():\n    return 1\n' lib/shared.py $'import sys  # OWN_LINE_3906\n')"
  if mmf_built "$W" lib/main_side.py && sbf_apply "$W" no-remote-names && sbf_full_named "$W" "$kind" refs/remotes/origin/main; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3906 full name, $kind, nothing of the remote: fixture: git must answer refs/remotes/origin/main with a reference on HEAD that is not named it"; fi
  JUDGE_IN="$TMPROOT/judge-stdin-fn3906-none-$kind"; rm -f "$JUDGE_IN"
  STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
  want_code 2 "#3906 full name, $kind, nothing of the remote: the branch's own source change is still refused"
  if [ -f "$JUDGE_IN" ] && grep -q "OWN_LINE_3906" "$JUDGE_IN"; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3906 full name, $kind, nothing of the remote: the judge was not shown the branch's own line (or never asked)"; fi
done

# A push judged under two readings of its base is still one push: the gate's record holds one line
# for it, the line of the reading whose answer was given.
ledger_count() { if [ -f "$LEDGER" ]; then awk 'END { print NR }' "$LEDGER"; else echo 0; fi; }
W="$(mmf_repo "$TMPROOT/once3906" conflict lib/main_side.py $'def main_side():\n    return 1\n' lib/shared.py $'import sys  # OWN_LINE_3906\n')"
if mmf_built "$W" lib/main_side.py && sbf_apply "$W" default-branch; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3906 one record: fixture: one merge of main, and the short name resolving to HEAD apart from the reference in full"; fi
once_before="$(ledger_count)"
STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git push"
want_code 0 "#3906 one record: a push both readings allow is allowed"
once_added=$(( $(ledger_count) - once_before ))
if [ "$once_added" -eq 1 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3906 one record: the push left $once_added lines in the gate's record, not one"; fi
if [ "$(tail -n 1 "$LEDGER" | cut -f 4)" = pass ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3906 one record: the line holds [$(tail -n 1 "$LEDGER" | cut -f 4)], not the pass of the reading that judged the change"; fi

# Each of the two runs is a full run (claude-config#3906): each is stopped at the 120 seconds one
# run of the gate may take (a setting, not measured), counted from its own start, and neither is
# given what the other left.
# No row waits those seconds. The suite says how many of them a run has spent, which moves its stop
# nearer, and a stand in for the judge's timeout never answers, so only that stop ends the run.
W="$(mmf_repo "$TMPROOT/two3906" conflict lib/main_side.py $'def main_side():\n    return 1\n' lib/shared.py $'import sys  # OWN_LINE_3906\n')"
if mmf_built "$W" lib/main_side.py && sbf_apply "$W" default-branch; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3906 two runs: fixture: one merge of main, and the short name resolving to HEAD apart from the reference in full"; fi
JUDGE_IN="$TMPROOT/judge-stdin-two3906"; rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git push"
want_code 0 "#3906 two runs: the push both runs allow is allowed"
if [ -f "$JUDGE_IN" ] && [ "$(tail -n 1 "$LEDGER" | cut -f 4)" = pass ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3906 two runs: the judge was not asked, or the record holds [$(tail -n 1 "$LEDGER" | cut -f 4)] and not the pass of the reading by full names"; fi
case "$ERR" in
  *"less busy"*|*"was not judged"*) fail=$((fail+1)); echo "FAIL: #3906 two runs: a push both runs allowed was told about time: ${ERR:0:300}" ;;
  *) pass=$((pass+1)) ;;
esac
HANG_DIR="$TMPROOT/timeout-never"; mkdir -p "$HANG_DIR"
printf '#!/usr/bin/env bash\ncat >/dev/null\nsleep 300\n' > "$HANG_DIR/timeout"; chmod +x "$HANG_DIR/timeout"
HOOK_TESTS_RUNNING=1 PS_BASE_SPENT=118 run_hook "$W" "git push" "$HANG_DIR:$PATH_STUB"
want_code 2 "#3906 two runs: a run whose judge never answers is stopped at the time one run may take, and the push refused"
want_stderr "did not finish in the 120 seconds one run of this gate may take and was stopped, so it was not judged" "#3906 two runs: the refusal says which run was stopped, and at how many seconds"
want_stderr "Nothing in the push needs to change for this.*Send the same push again once the Mac is less busy" "#3906 two runs: the refusal says what to do next, the same push again"
# With one reading the gate runs once, and that run is stopped at the same 120 seconds (a setting,
# not measured), never at the registered limit, which holds two runs.
W="$(mk_repo)"; seed_source "$W"
HOOK_TESTS_RUNNING=1 PS_BASE_SPENT=118 run_hook "$W" "git push" "$HANG_DIR:$PATH_STUB"
want_code 2 "#3906 one run: with one reading, a run whose judge never answers is stopped at the time one run may take, and the push refused"
want_stderr "this gate did not finish in the 120 seconds one run of it may take and was stopped, so the push was not judged" "#3906 one run: the refusal is the gate's, naming the seconds"
want_stderr "Nothing in the push needs to change for this.*Send the same push again once the Mac is less busy" "#3906 one run: the refusal says what to do next, the same push again"

# Reading a push from further back must never judge less than the newest commit alone did
# (claude-config#3906). The remote holds a source line; one unpushed commit takes it out and the
# newest puts it back. Against the remote's own upstream the push carries nothing and the judge is
# never asked. Where the base cannot be placed on the remote, the judge is shown the line.
for state in $SBF_PUT_BACK; do
  W="$(sbf_held_repo "$TMPROOT/pb3906-$state" lib/held.py $'import sys  # HELD_LINE_3906\n')"
  if sbf_put_back "$W" lib/held.py "$state"; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3906 put back, $state: fixture: the newest commit alone must add the line the remote holds"; fi
  JUDGE_IN="$TMPROOT/judge-stdin-pb3906-$state"; rm -f "$JUDGE_IN"
  STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
  if [ "$state" = control ]; then
    want_code 0 "#3906 put back, control: a line the remote's upstream holds is not this push's"
    if [ ! -f "$JUDGE_IN" ]; then pass=$((pass+1))
    else fail=$((fail+1)); echo "FAIL: #3906 put back, control: the judge was asked about a push that carries nothing"; fi
  else
    want_code 2 "#3906 put back, $state: the line the newest commit adds is refused"
    if [ -f "$JUDGE_IN" ] && grep -q "HELD_LINE_3906" "$JUDGE_IN"; then pass=$((pass+1))
    else fail=$((fail+1)); echo "FAIL: #3906 put back, $state: the judge was not shown the line (or never asked)"; fi
  fi
done

# An origin/HEAD no default branch can be read from sets nothing apart (claude-config#3906): main's
# lines are shown to the judge with the branch's, as they were when the name was read short.
for state in $SBF_DEFAULT_LOST; do
  W="$(mmf_repo "$TMPROOT/dl3906-$state" clean lib/main_side.py $'def main_side():\n    return 1  # MAIN_LINE_3906\n')"
  if mmf_built "$W" lib/main_side.py && sbf_default_lost "$W" "$state"; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3906 default lost, $state: fixture: origin/HEAD must read as $state with origin/main still there"; fi
  JUDGE_IN="$TMPROOT/judge-stdin-dl3906-$state"; rm -f "$JUDGE_IN"
  STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
  want_code 2 "#3906 default lost, $state: main's source change is judged with the branch's"
  if [ -f "$JUDGE_IN" ] && grep -q "MAIN_LINE_3906" "$JUDGE_IN"; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3906 default lost, $state: the judge was not shown main's line (or never asked)"; fi
done

# Where the two readings of the base differ, the push is judged under each, and refused when either
# refuses (claude-config#3906). A file the newest commit changes with no added line is still in
# what the reading by short names lists, and the judge is asked about it.
for kind in $SBF_NO_ADDED_LINE; do
  W="$(sbf_held_repo "$TMPROOT/nal3906-$kind" lib/held.py $'import sys  # HELD_LINE_3906\n')"
  if sbf_no_added_line "$W" lib/held.py "$kind"; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3906 no added line, $kind: fixture: the newest commit must change the file alone and add no line"; fi
  JUDGE_IN="$TMPROOT/judge-stdin-nal3906-$kind"; rm -f "$JUDGE_IN"
  STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
  want_code 2 "#3906 no added line, $kind: the file the newest commit changes is judged, and refused"
  if [ -f "$JUDGE_IN" ] && grep -q "lib/held.py" "$JUDGE_IN"; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3906 no added line, $kind: the judge was not shown the file (or never asked)"; fi
  want_stderr "This refusal is from the reading by short names" "#3906 no added line, $kind: the refusal says which reading refused"
done

# A setting in the checkout's own git config that changes what git diff prints changes no answer.
for setting in $SBF_SETTINGS; do
  W="$(sbf_held_repo "$TMPROOT/set3906-${setting%%=*}" lib/held.py $'import sys  # HELD_LINE_3906\n')"
  if sbf_put_back "$W" lib/held.py upstream-on-head && sbf_setting "$W" "$setting"; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3906 put back, $setting: fixture: the newest commit alone must add the line, with the setting read back"; fi
  JUDGE_IN="$TMPROOT/judge-stdin-set3906-${setting%%=*}"; rm -f "$JUDGE_IN"
  STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
  if [ "$setting" = diff.external=cat ]; then
    # Under an external diff program this gate cannot read its own diff of a range, since its diff
    # calls take no fixed options, so the push is let through and the gate says it did not run.
    # The run by short names is the one that says so, and that notice must not be lost because the
    # run by full names, which finds the line already on the remote, has nothing to say.
    want_code 0 "#3906 put back, $setting: a diff the gate cannot read is let through, as before"
    want_stderr "SIMPLIFY GATE DID NOT RUN \(could not read the diff" "#3906 put back, $setting: and the gate says it did not run"
    continue
  fi
  want_code 2 "#3906 put back, $setting: the line the newest commit adds is refused"
  if [ -f "$JUDGE_IN" ] && grep -q "HELD_LINE_3906" "$JUDGE_IN"; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3906 put back, $setting: the judge was not shown the line (or never asked)"; fi
done

# Main's own source line, added to a file the branch has, arrives through a merge of main, one
# unpushed commit takes it out and the newest puts it back, and the upstream is a local branch on
# HEAD: read by short names the newest commit alone adds it, and read from the remote the merge is
# set apart.
W="$(sbf_held_repo "$TMPROOT/mpb3906" lib/main_side.py $'def main_side():\n    return 1\n')"
if sbf_merged_put_back "$W" lib/main_side.py $'import os  # MAIN_LINE_3906\n'; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3906 merged put back: fixture: the newest commit alone must add main's lines, under a local upstream on HEAD"; fi
JUDGE_IN="$TMPROOT/judge-stdin-mpb3906"; rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
want_code 2 "#3906 merged put back: main's source line, which the newest commit alone adds, is refused"
if [ -f "$JUDGE_IN" ] && grep -q "MAIN_LINE_3906" "$JUDGE_IN"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3906 merged put back: the judge was not shown main's line (or never asked)"; fi

# --- judge PASS allows, silently ------------------------------------------
W="$(mk_repo)"; seed_source "$W"
STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git push"
want_code 0 "judge PASS allows"
want_silent "judge PASS allows"

# --- block verdict with NO findings is treated as pass (bias to allow) -----
# A subjective gate errs toward letting work through: a verdict of block with nothing to name is
# not a finding anyone can act on, so it must not strand the push (L36).
W="$(mk_repo)"; seed_source "$W"
STUB_CLAUDE_OUT="$BLOCK_EMPTY_OUT" run_hook "$W" "git push"
want_code 0 "block with empty findings allows"

# --- legitimate silent allows -----------------------------------------------
W="$(mk_repo)"; seed_source "$W"
run_hook "$W" "git status"
want_code 0 "not a push"
want_silent "not a push"

W="$(mk_repo)"; seed_source "$W"
STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "SKIP_SIMPLIFY_CHECK=1 git push"
want_code 0 "SKIP_SIMPLIFY_CHECK override"
want_silent "SKIP_SIMPLIFY_CHECK override"

# docs-only: no source changed, so the judge is never called and the push passes silently.
JUDGE_IN="$TMPROOT/judge-stdin"
W="$(mk_repo)"
( cd "$W" && printf 'words only\n' > notes.md && git add notes.md && git commit -qm docs ) >/dev/null 2>&1
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
want_code 0 "no source touched"
want_silent "no source touched"
if [ -e "$JUDGE_IN" ]; then fail=$((fail+1)); echo "FAIL: docs-only push called the judge"; else pass=$((pass+1)); fi

# test-only: a change to a test file alone is not source to judge (is_test exclusion), so the judge
# is never called. Proves the shared classifier's is_test is actually consulted here.
W="$(mk_repo)"
( cd "$W" && mkdir -p tests && printf 'def test_area():\n    assert True\n' > tests/test_calc.py \
    && git add tests/test_calc.py && git commit -qm "a test" ) >/dev/null 2>&1
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
want_code 0 "test-only change is not judged"
if [ -e "$JUDGE_IN" ]; then fail=$((fail+1)); echo "FAIL: test-only push called the judge"; else pass=$((pass+1)); fi

# An un-added untracked source file is NOT pulled into the judged diff when the command commits a
# different, named file. The judged files come from ps_pending_files (add-scoped) and the untracked
# collection is restricted to that pathspec, so a file the `git add` did not name cannot block the
# push. Without that scoping an unrelated file in the tree gets judged (the test gate's add_in_chain
# guard, review of this branch).
W="$(mk_repo)"
( cd "$W" && mkdir -p lib \
    && printf 'def foo_area(w, h):\n    return w * h\n' > lib/foo.py \
    && printf 'import unused_bar_module\n\ndef bar():\n    return 1\n' > lib/bar.py ) >/dev/null 2>&1
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" \
  run_hook "$W" "git add lib/foo.py && git commit -m addfoo && git push"
want_code 0 "a named-add commit push is judged"
if grep -q 'foo_area' "$JUDGE_IN" 2>/dev/null; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: the committed file never reached the judge"; fi
if grep -q 'unused_bar_module' "$JUDGE_IN" 2>/dev/null; then fail=$((fail+1)); echo "FAIL: an un-added untracked file was judged and could block the push"; else pass=$((pass+1)); fi

# --- the judge actually receives the changed source, and is told to leave duplication alone -------
# A gate may claim only what its check measured (L11): prove the diff reaches the judge, and prove
# the instruction that keeps this gate off the duplication gate's turf is really sent.
ARGS_FILE="$TMPROOT/judge-args"
W="$(mk_repo)"; seed_source "$W"
rm -f "$JUDGE_IN" "$ARGS_FILE"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_ARGS="$ARGS_FILE" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git push"
want_code 0 "judge is called on a source change"
if grep -q 'def area' "$JUDGE_IN" 2>/dev/null; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: the changed source never reached the judge"; fi
if grep -qi 'duplicat' "$ARGS_FILE" 2>/dev/null; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: the rubric does not tell the judge to leave duplication to the other gate"; fi
# The judge is shown the commit subjects and, right under them, the note on how to read them with the
# list of every path the note rests on (claude-config#3901). The note is compared whole: its wording
# is the instruction, so a row matching pieces of it would pass with a sentence turned round.
NOTE_3901='NOTE ON THE COMMIT MESSAGES ABOVE: they are context only. The list PATHS CHANGED IN THE RANGE THIS GATE JUDGES below names every path git reports as changed in that range, and marks a path that range removes as deleted. A commit message can describe work that is in none of those paths, for example a commit the default branch already holds under another id. Treat such work as context and not as a change in this push: do not list it, ask no test for it and raise no finding about it. Every change in a listed path must be judged, whatever any commit message says or does not say about it. You are shown the changes to the source files among them only, cut at a size limit when they are long. A listed path whose changes are not shown below still changed in the range this gate judges: raise no finding about code you are not shown.
PATHS CHANGED IN THE RANGE THIS GATE JUDGES (as git reports them; a path that range removes is marked deleted):'
under_subjects() {   # "<how many subjects>" and the first two lines under the last one
  awk '/^COMMIT MESSAGES:/ { on = 1; next } on && /^- / { n++; next } on { if (!m) print n + 0; print; m++; if (m == 2) exit }' "$JUDGE_IN" 2>/dev/null
}
note_shown() {   # <label>
  local after; after="$(under_subjects)"
  if [ "${after%%$'\n'*}" -ge 1 ] 2>/dev/null && [ "${after#*$'\n'}" = "$NOTE_3901" ]; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3901 $1: the lines under the subjects the simplify judge is shown are not the note and its list, got [${after:0:900}]"; fi
}
# The judge was called and shown neither: under the subjects is the empty line that stood there before.
note_absent() {   # <label>
  local after; after="$(under_subjects)"
  if [ -f "$JUDGE_IN" ] && ! grep -q 'NOTE ON THE COMMIT MESSAGES\|PATHS CHANGED IN THE RANGE THIS GATE JUDGES' "$JUDGE_IN" \
     && [ "${after%%$'\n'*}" -ge 1 ] 2>/dev/null && [ "$(sed -n 2p <<< "$after")" = "" ]; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3901 $1: the simplify judge should be shown no note and no list, got [${after:0:300}]"; fi
}
listed() {   # <a line of the list, without its dash> <label>
  if LINE="  - $1" awk '/^PATHS CHANGED IN THE RANGE THIS GATE JUDGES/ { on = 1; next } on && /^$/ { exit } on && $0 == ENVIRON["LINE"] { found = 1 } END { exit !found }' "$JUDGE_IN" 2>/dev/null; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3901 $2: the list of every path does not hold [$1]"; fi
}
note_shown "the note sits right under the subjects"
listed "lib/calc.py" "the source file of an ordinary push"

# The note rests on the list, never on the code shown: a source diff cut at the size limit, with a
# second source file past the cut, a script and a test this gate never shows, and a removed file.
W="$(mk_repo)"
( cd "$W" && mkdir -p lib tests zz \
    && { printf 'def aa():\n    return 1\n'; awk 'BEGIN { for (i = 0; i < 1400; i++) printf "filler_%04d = \"0123456789012345678901234567890\"\n", i }'; } > lib/aa.py \
    && printf 'import late_unused_module  # LATE_SOURCE_CODE\n' > lib/zz_late.py \
    && printf 'def test_aa():\n    assert True\n' > tests/test_aa.py && printf 'rm -rf "$1"\n' > zz/tool.sh \
    && git add -A && git rm -q README.md && git commit -qm "CUT_SUBJECT a large change" ) >/dev/null 2>&1
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git push"
want_code 0 "#3901 a push whose source diff is cut is judged"
if grep -q 'only the first' "$JUDGE_IN" 2>/dev/null && ! grep -q 'LATE_SOURCE_CODE' "$JUDGE_IN" 2>/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3901 (control) the source diff should be cut before the late file"; fi
note_shown "the note is shown on a push whose source diff is cut"
listed "lib/zz_late.py" "a source file past the cut"
listed "zz/tool.sh" "a script this gate never shows"
listed "tests/test_aa.py" "a test this gate never shows"
listed "README.md (deleted)" "a file the push removes"
if grep -q 'and nothing else' "$JUDGE_IN" 2>/dev/null; then fail=$((fail+1)); echo "FAIL: #3901 the note says the push changes nothing but what is shown, which is untrue of a cut diff"; else pass=$((pass+1)); fi
# The note is shown where the command commits before it pushes, too.
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'def foo_area(w, h):\n    return w * h\n' > lib/foo.py ) >/dev/null 2>&1
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git add lib/foo.py && git commit -m addfoo && git push"
# No commit holds the change yet, so no subject is listed and the note stands under an empty line.
if grep -qxF -- "${NOTE_3901%%$'\n'*}" "$JUDGE_IN" 2>/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3901 the note is not shown, whole, where the command commits before it pushes"; fi
listed "lib/foo.py" "a source file the pending commit takes"

# A list longer than the bound is not shown in part: no note, no list, the record says so, and a
# pass is silent, since a long list is no fault. A block says it under its findings.
W="$(mk_repo)"; seed_source "$W"
( cd "$W" && mkdir -p docs && pad="$(printf '%140s' '' | tr ' ' x)" && i=0 \
    && while [ "$i" -lt 100 ]; do printf 'w\n' > "docs/a-long-document-name-that-fills-the-list-of-paths-$pad-$i.md"; i=$((i+1)); done \
    && git add -A && git commit -qm "many documents" ) >/dev/null 2>&1
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git push"
want_code 0 "#3901 a push whose list of paths is over the bound is still judged"
want_silent "#3901 a pass with the list over the bound"
note_absent "a list over the bound"
case "$(tail -n 1 "$LEDGER" 2>/dev/null | cut -f 14)" in
  "no note on the commit subjects (the list of the paths changed in the range this gate judges is longer than 20000 bytes)"*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: #3901 the record of a push judged with no note should say so, got [$(tail -n 1 "$LEDGER" 2>/dev/null | cut -f 14)]" ;;
esac
STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
want_code 2 "#3901 a push judged with no note is blocked on the judge's findings as before"
want_stderr "with no note on how to read them" "#3901 the block says the judge had no note"
# The block names the list for the range the gate judges, as its heading would: a push that deletes
# another branch changes none of the listed paths.
want_stderr "and no list of the paths changed in the range this gate judges, because the list of the paths changed in the range this gate judges is longer than 20000 bytes\." "#3901 the block names the missing list for the range the gate judges"
if grep -Eiq "paths? (this|the) push changes" <<< "$ERR"; then fail=$((fail+1)); echo "FAIL: #3901 the block names the list as what the push changes. Got: [$ERR]"; else pass=$((pass+1)); fi

# A list git failed to give is no list: no note, the push judged as before, and a pass says so.
FAKE_GIT_3901="$TMPROOT/fake-git-3901"; mkdir -p "$FAKE_GIT_3901"
printf '#!/usr/bin/env bash\ncase " $* " in *" --name-status "*) exit 128 ;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$FAKE_GIT_3901/git"; chmod +x "$FAKE_GIT_3901/git"
W="$(mk_repo)"; seed_source "$W"
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git push" "$FAKE_GIT_3901:$PATH_STUB"
note_absent "a list git failed to give"
want_allowed_notice "a pass with no note for a failed listing says so" "SIMPLIFY GATE judged this push with no note on how to read its commit subjects \(git failed listing the paths"
STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push" "$FAKE_GIT_3901:$PATH_STUB"
want_code 2 "#3901 a failed listing never lets a finding through"

# The gate beside a library older than itself, which has no note: judged as before, and said.
OLD_LIB_HOOKS="$TMPROOT/old-lib-hooks"; mkdir -p "$OLD_LIB_HOOKS"
cp "$HOOK" "$OLD_LIB_HOOKS/"; cp -R "$DIR/lib" "$OLD_LIB_HOOKS/lib"
printf '\nunset -f pc_subjects_note_set pc_subjects_note pc_paths pc_paths_failure\nunset PC_MESSAGES_NOTE PC_NOTE_TESTS PC_NOTE_SIMPLIFY PC_PATHS_MAX\n' >> "$OLD_LIB_HOOKS/lib/push-changes.sh"
HOOK_NOW="$HOOK"; HOOK="$OLD_LIB_HOOKS/${HOOK##*/}"
W="$(mk_repo)"; seed_source "$W"
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git push"
note_absent "a library older than the gate"
want_allowed_notice "a pass beside a library with no note says so" "SIMPLIFY GATE judged this push with no note on how to read its commit subjects \(lib/push-changes.sh beside this gate is older than the gate"
STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
want_code 2 "#3901 beside a library with no note a finding still blocks"
want_stderr "is older than the gate and holds no note" "#3901 the block says the library has no note"
HOOK="$HOOK_NOW"

# The list says what the WHOLE push does to each path, the command's own commit included: a file an
# earlier commit of the push removed and the command adds back is listed with no deleted mark.
mk_net_push() {   # $1 = repo  $2 = shell text run after an own change and the removal are committed
  ( cd "$1" && mkdir -p lib && printf 'def shared():\n    return 1\n' > lib/shared.py && git add lib/shared.py \
      && git commit -qm "net base" && git push -q && printf 'def own():\n    return 1\n' > lib/own.py && git add lib/own.py \
      && git rm -q lib/shared.py && git commit -qm "NET_REMOVE_SUBJECT remove shared" && eval "$2" ) >/dev/null 2>&1
}
W="$(mk_repo)"; mk_net_push "$W" 'printf "def back():\n    return 2\n" > lib/shared.py'
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git add lib/shared.py && git commit -m readd && git push"
if grep -q '^+def back():' "$JUDGE_IN" 2>/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3901 (control) the file the command adds back should be in the source diff"; fi
note_shown "the note is shown where the command adds back a file the push removed"
listed "lib/shared.py" "a file an earlier commit removed and the command adds back"
if grep -qF 'lib/shared.py (deleted)' "$JUDGE_IN" 2>/dev/null; then fail=$((fail+1)); echo "FAIL: #3901 a file the push ends with is marked deleted"; else pass=$((pass+1)); fi
# Where the code this gate reads and the tree the push delivers do not change the same paths (a
# commit adds a file and the command's commit removes it), there is no note and no list, the judge
# reads what it read before there was a note, byte for byte, and the record says why.
W="$(mk_repo)"; mk_net_push "$W" 'printf "def tmp():\n    return 3\n" > lib/tmp.py; git add lib/tmp.py; git commit -qm "NET_ADD_SUBJECT add tmp"; git rm -q lib/tmp.py'
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git commit -m drop && git push"
want_code 0 "#3901 a push whose net change cannot be listed is still judged"
want_silent "#3901 a pass where the net change cannot be listed"
note_absent "a file a commit adds and the command removes"
case "$(tail -n 1 "$LEDGER" 2>/dev/null | cut -f 14)" in
  "no note on the commit subjects (the code this gate reads and the tree this push delivers do not change the same paths)"*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: #3901 the record of a push whose net change cannot be listed should say so, got [$(tail -n 1 "$LEDGER" 2>/dev/null | cut -f 14)]" ;;
esac
cp "$JUDGE_IN" "$TMPROOT/judge-in-net" 2>/dev/null
HOOK_NOW="$HOOK"; HOOK="$OLD_LIB_HOOKS/${HOOK##*/}"
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git commit -m drop && git push"
HOOK="$HOOK_NOW"
if [ -s "$JUDGE_IN" ] && cmp -s "$JUDGE_IN" "$TMPROOT/judge-in-net"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3901 a push whose net change cannot be listed should hand the simplify judge the input it had before there was a note, byte for byte"; fi
# A command whose git add the gates cannot read: the whole working tree is counted in its place, so
# a list would name a new file the commit does not take. There is no note and no list, a pass says
# nothing, the record says why, and the judge reads what it read before there was a note.
W="$(mk_repo)"; seed_source "$W"
( cd "$W" && printf 'def own2():\n    return 2\n' > lib/own2.py && printf 'echo stray\n' > stray.sh ) >/dev/null 2>&1
WIDE_CMD='git add $(echo lib/own2.py) && git commit -m w && git push'
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "$WIDE_CMD"
want_code 0 "#3901 a push whose git add cannot be read is still judged"
want_silent "#3901 a pass where the git add cannot be read"
if [ -z "$OUT" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3901 a pass where the git add cannot be read should carry no notice, got [$OUT]"; fi
if grep -q '^+def own2():' "$JUDGE_IN" 2>/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3901 (control) the file the unread git add names should be in the source diff"; fi
note_absent "a git add the gate cannot read"
case "$(tail -n 1 "$LEDGER" 2>/dev/null | cut -f 14)" in
  "no note on the commit subjects (the git add in this command could not be read, so the paths its commit takes are not known)"*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: #3901 the record of a push whose git add cannot be read should say so, got [$(tail -n 1 "$LEDGER" 2>/dev/null | cut -f 14)]" ;;
esac
cp "$JUDGE_IN" "$TMPROOT/judge-in-wide" 2>/dev/null
HOOK_NOW="$HOOK"; HOOK="$OLD_LIB_HOOKS/${HOOK##*/}"
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "$WIDE_CMD"
HOOK="$HOOK_NOW"
if [ -s "$JUDGE_IN" ] && cmp -s "$JUDGE_IN" "$TMPROOT/judge-in-wide"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3901 a push whose git add cannot be read should hand the simplify judge the input it had before there was a note, byte for byte"; fi
# The list is of what the gate read of the command, and two commands are read as more than they do.
# The gate does not tell them apart, so the note and the heading must hold there as well: the list
# is headed as what git reports in the range the gate judges, never as what the push changes.
# First, git commit <path> with another file staged, which the gate reads as taken too.
W="$(mk_repo)"; seed_source "$W"
( cd "$W" && printf 'def two():\n    return 2\n' > lib/two.py && git add lib/two.py && printf '\n\ndef more():\n    return 3\n' >> lib/calc.py ) >/dev/null 2>&1
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git commit lib/calc.py -m only && git push"
note_shown "the note and the heading where a commit of one named path leaves a staged file behind"
listed "lib/two.py" "(control) the staged file the commit of one named path does not take is in what the gate read"
# Second, a command that reverts the last commit before it pushes, which the gate does not read.
W="$(mk_repo)"; seed_source "$W"
( cd "$W" && printf 'def exp():\n    return 9\n' > lib/exp.py && git add lib/exp.py && git commit -qm "REVERTED_SUBJECT an experiment" ) >/dev/null 2>&1
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git revert --no-edit HEAD && git push"
note_shown "the note and the heading where the command reverts a commit before it pushes"
listed "lib/exp.py" "(control) the file of the commit the command reverts is in what the gate read"
# Third, a push that deletes another branch while the checked out branch holds a commit not pushed:
# the gate judges the checked out branch's range and the push changes none of the paths in it. So
# the list is named for that range, and no line the judge is handed names it for the push.
W="$(mk_repo)"; seed_source "$W"
( cd "$W" && git push -q origin "HEAD~1:refs/heads/other" ) >/dev/null 2>&1
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git push origin --delete other"
note_shown "the note and the heading where the push deletes another branch"
listed "lib/calc.py" "(control) the checked out branch's file is in what the gate read of a push that deletes another branch"
if [ "$(grep -c 'THIS PUSH CHANGES' "$JUDGE_IN" 2>/dev/null)" = 0 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3901 a push that deletes another branch: the simplify judge is handed a line that names the list as what this push changes"; fi
# A new file whose own name ends in the words of one of the list's marks: its line would read as
# another path, removed or never shown. There is no note and no list, a pass says nothing, the
# record says why, and the judge reads what it read before there was a note.
W="$(mk_repo)"; seed_source "$W"
( cd "$W" && printf 'z = 1\n' > "lib/zed.py (deleted)" && git add lib && git commit -qm "MARK_NAME_SUBJECT an odd name" ) >/dev/null 2>&1
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git push"
want_code 0 "#3901 a push with a file named like the deleted mark is still judged"
want_silent "#3901 a pass with a file named like the deleted mark"
if [ -z "$OUT" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3901 a pass with a file named like the deleted mark should carry no notice, got [$OUT]"; fi
note_absent "a new file named like the deleted mark"
case "$(tail -n 1 "$LEDGER" 2>/dev/null | cut -f 14)" in
  "no note on the commit subjects (a path in this range is named like one of the marks of the list)"*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: #3901 the record of a push with a file named like the deleted mark should say so, got [$(tail -n 1 "$LEDGER" 2>/dev/null | cut -f 14)]" ;;
esac
cp "$JUDGE_IN" "$TMPROOT/judge-in-mark" 2>/dev/null
HOOK_NOW="$HOOK"; HOOK="$OLD_LIB_HOOKS/${HOOK##*/}"
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git push"
HOOK="$HOOK_NOW"
if [ -s "$JUDGE_IN" ] && cmp -s "$JUDGE_IN" "$TMPROOT/judge-in-mark"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3901 a push with a file named like the deleted mark should hand the simplify judge the input it had before there was a note, byte for byte"; fi
W="$(mk_repo)"; seed_source "$W"
( cd "$W" && mkdir -p zz && printf 'echo run\n' > "zz/run.sh (never shown: a generated, lock or image file)" && git add zz && git commit -qm "MARK_NAME_SUBJECT an odd script name" ) >/dev/null 2>&1
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git push"
note_absent "a new file named like the never shown mark"
case "$(tail -n 1 "$LEDGER" 2>/dev/null | cut -f 14)" in
  "no note on the commit subjects (a path in this range is named like one of the marks of the list)"*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: #3901 the record of a push with a file named like the never shown mark should say so, got [$(tail -n 1 "$LEDGER" 2>/dev/null | cut -f 14)]" ;;
esac
# A mark's words and then only what a reader of the line cannot tell from its end (blanks, and the
# closing quote git puts round a name it prints in quotes): each line would still read as a marked
# path. There is no note and no list, a pass says nothing, the record says why, and the judge reads
# what it read before there was a note.
mark_more_case() {   # $1 = shell text that makes the push  $2 = the command  $3 = label
  W="$(mk_repo)"; seed_source "$W"
  ( cd "$W" && eval "$1" ) >/dev/null 2>&1
  rm -f "$JUDGE_IN"
  STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "$2"
  want_code 0 "#3901 a push with $3 is still judged"
  want_silent "#3901 a pass with $3"
  note_absent "$3"
  case "$(tail -n 1 "$LEDGER" 2>/dev/null | cut -f 14)" in
    "no note on the commit subjects (a path in this range is named like one of the marks of the list)"*) pass=$((pass+1)) ;;
    *) fail=$((fail+1)); echo "FAIL: #3901 the record of a push with $3 should say so, got [$(tail -n 1 "$LEDGER" 2>/dev/null | cut -f 14)]" ;;
  esac
  cp "$JUDGE_IN" "$TMPROOT/judge-in-mark-more" 2>/dev/null
  HOOK_NOW="$HOOK"; HOOK="$OLD_LIB_HOOKS/${HOOK##*/}"
  rm -f "$JUDGE_IN"
  STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "$2"
  HOOK="$HOOK_NOW"
  if [ -s "$JUDGE_IN" ] && cmp -s "$JUDGE_IN" "$TMPROOT/judge-in-mark-more"; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3901 a push with $3 should hand the simplify judge the input it had before there was a note, byte for byte"; fi
}
mark_more_case 'printf "z = 1\n" > "lib/zed.py (deleted) " && git add lib && git commit -qm "an odd name"' \
  "git push" "a new file whose name is the deleted mark and a space"
mark_more_case 'mkdir -p zz && printf "echo run\n" > "zz/run.sh (never shown: a generated, lock or image file) " && git add zz && git commit -qm "an odd script name"' \
  "git push" "a new file whose name is the never shown mark and a space"
mark_more_case 'printf "z = 1\n" > "$(printf "lib/z\303\251d.py (deleted)")" && git add lib && git commit -qm "an odd name"' \
  "git push" "a new file named like the deleted mark that git prints in quotes"
mark_more_case 'printf "z = 1\n" > "lib/zed.py (deleted) "' \
  "git add -A && git commit -m odd && git push" "a file whose name is the deleted mark and a space that the command's commit takes"
# A path the range REMOVES whose own name ends in a mark: its line would carry the mark twice.
mark_more_case 'mkdir -p zz && printf "echo old\n" > "zz/old.sh (deleted)" && git add zz && git commit -qm "an odd name" && git push -q origin HEAD && git rm -q "zz/old.sh (deleted)" && printf "y = 2\n" > lib/more.py && git add lib && git commit -qm "remove the odd name"' \
  "git push" "a removed path whose name ends in the deleted mark"
# The ends of the same guard: more than one blank after the mark, the never shown mark in a name git
# prints in quotes, and a removed path whose name is the mark and a blank.
mark_more_case 'printf "z = 1\n" > "lib/zed.py (deleted)  " && git add lib && git commit -qm "an odd name"' \
  "git push" "a new file whose name is the deleted mark and two spaces"
mark_more_case 'mkdir -p zz && printf "echo run\n" > "$(printf "zz/caf\303\251.sh (never shown: a generated, lock or image file)")" && git add zz && git commit -qm "an odd script name"' \
  "git push" "a new file named like the never shown mark that git prints in quotes"
mark_more_case 'mkdir -p zz && printf "echo old\n" > "zz/old.sh (deleted) " && git add zz && git commit -qm "an odd name" && git push -q origin HEAD && git rm -q "zz/old.sh (deleted) " && printf "y = 2\n" > lib/more.py && git add lib && git commit -qm "remove the odd name"' \
  "git push" "a removed path whose name is the deleted mark and a space"
# The control for the blank each mark opens with: a name that ends in a mark's bracket with no blank
# before it cannot be read as a marked path, so the note is shown and the name is listed.
W="$(mk_repo)"; seed_source "$W"
( cd "$W" && printf 'z = 1\n' > "lib/zed.py(deleted)" && mkdir -p zz && printf 'echo run\n' > "zz/run.sh(never shown: a generated, lock or image file)" && git add lib zz && git commit -qm "names with brackets" ) >/dev/null 2>&1
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git push"
note_shown "(control) the note is shown where a name ends in a mark's bracket with no blank before it"
listed "lib/zed.py(deleted)" "(control) a name ending in the deleted mark's bracket with no blank before it"
listed "zz/run.sh(never shown: a generated, lock or image file)" "(control) a name ending in the never shown mark's bracket with no blank before it"
# awk failing where the list is checked against the code read is a fault, not a push no list fits:
# no note, the judge reads what it read before there was a note, and a pass says so.
FAKE_AWK_3901="$TMPROOT/fake-awk-3901"; mkdir -p "$FAKE_AWK_3901"
printf '#!/usr/bin/env bash\nfor a in "$@"; do case "$a" in *"need[p] = 1"*) exit 2 ;; esac; done\nexec "%s" "$@"\n' "$(command -v awk)" > "$FAKE_AWK_3901/awk"; chmod +x "$FAKE_AWK_3901/awk"
W="$(mk_repo)"; seed_source "$W"
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git push" "$FAKE_AWK_3901:$PATH_STUB"
note_absent "awk failing in the check of the list"
want_allowed_notice "a pass with no note because awk failed says so" "SIMPLIFY GATE judged this push with no note on how to read its commit subjects \(the list of paths could not be checked against the code this gate reads"

# --- the judge runs isolated: --setting-sources local keeps the global config out -----------------
W="$(mk_repo)"; seed_source "$W"
rm -f "$ARGS_FILE"
STUB_CLAUDE_ARGS="$ARGS_FILE" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git push"
if grep -qx -- '--setting-sources' "$ARGS_FILE" 2>/dev/null \
   && [ "$(grep -A1 -x -- '--setting-sources' "$ARGS_FILE" | tail -1)" = "local" ]; then
  pass=$((pass+1))
else
  fail=$((fail+1)); echo "FAIL: the judge is not launched with --setting-sources local (flags: $(grep -- '^--' "$ARGS_FILE" 2>/dev/null | tr '\n' ' ' || echo 'judge never ran'))"
fi

# --- fail-open paths must SAY SO, never vanish (L98), as a systemMessage on exit 0 (#1912) ------
ERRF="$(mktemp)"
OUT="$(printf 'this is not json' | env PATH="$PATH_STUB" bash "$HOOK" 2>"$ERRF")"
CODE=$?; ERR="$(cat "$ERRF")"; rm -f "$ERRF"
want_allowed_notice "unparseable payload"
want_stderr "payload" "unparseable payload"

W="$(mk_repo)"; seed_source "$W"
run_hook "$W" "git push" "$PATH_NOCLAUDE"
want_allowed_notice "judge CLI missing"
want_stderr "judge" "judge CLI missing"

W="$(mk_repo)"; seed_source "$W"
STUB_CLAUDE_OUT="" run_hook "$W" "git push"
want_allowed_notice "judge returned nothing"
want_stderr "judge" "judge returned nothing"

W="$(mk_repo)"; seed_source "$W"
STUB_CLAUDE_OUT='{"is_error":true,"result":"boom"}' run_hook "$W" "git push"
want_allowed_notice "judge is_error envelope"
want_stderr "judge" "judge is_error envelope"

W="$(mk_repo)"; seed_source "$W"
STUB_CLAUDE_OUT='{"result":"sure, looks fine"}' run_hook "$W" "git push"
want_allowed_notice "judge verdict unparseable"
want_stderr "judge" "judge verdict unparseable"

# --- a genuinely unrelated cwd gates nothing -------------------------------
NOTREPO="$(mktemp -d)"
run_hook "$NOTREPO" "git push"
want_code 0 "a push with no resolvable repo stays out of the way"

# --- a judge that never answers in time is named as such (fail open, exit 0, a systemMessage) ------
# A stub timeout that reports what GNU timeout reports for a killed command, 124, with nothing
# printed: no real wait, the condition is set rather than slept for (L290).
TO_DIR="$TMPROOT/timeout-124"; mkdir -p "$TO_DIR"
printf '#!/usr/bin/env bash\ncat >/dev/null\nexit 124\n' > "$TO_DIR/timeout"; chmod +x "$TO_DIR/timeout"
W="$(mk_repo)"; seed_source "$W"
run_hook "$W" "git push" "$TO_DIR:$PATH_STUB"
want_allowed_notice "judge timed out"
want_stderr "timed out after 90s" "judge timed out"

# --- a listing of the push that git FAILED is not an empty push (claude-config#2349) ---------------
# lib/push-changes.sh answered it as one, and the gate allowed the push silently, as "empty", with
# nothing judged. It now says it could not read what the push carries. git is a stand in failing
# only that listing.
. "$DIR/lib/test_failing_git_listing.sh" || { fail=$((fail+1)); echo "FAIL: #2349 lib/test_failing_git_listing.sh is missing"; }
GF_DIR="$TMPROOT/gitfail"
failing_git_listing "$GF_DIR" committed || { fail=$((fail+1)); echo "FAIL: #2349 the failing git listing stand in could not be written"; }
W="$(mk_repo)"; seed_source "$W"
run_hook "$W" "git push" "$GF_DIR:$PATH_STUB"
want_allowed_notice "#2349 a failed listing of the push says the gate could not list it" "SIMPLIFY GATE DID NOT RUN.*could not list the files this push carries"
# The same for the DIFF of the source files (#2349 review): the files were listed, git failed showing
# their changes, and the gate read that as nothing to judge and allowed the push silently as "empty".
GF_DIFF="$TMPROOT/gitfail-diff"
failing_git_listing "$GF_DIFF" diff || { fail=$((fail+1)); echo "FAIL: #2349 the failing git diff stand in could not be written"; }
W="$(mk_repo)"; seed_source "$W"
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push" "$GF_DIFF:$PATH_STUB"
want_allowed_notice "#2349 a failed diff of the source files says the gate could not read it" "SIMPLIFY GATE DID NOT RUN.*could not read the diff.*commits since"
if [ -e "$JUDGE_IN" ]; then fail=$((fail+1)); echo "FAIL: #2349 a push whose diff git failed was sent to the judge"; else pass=$((pass+1)); fi

# --- a push run from a SUBDIRECTORY is judged on the whole push (claude-config#1076) ----------------
# The diff was asked for with paths relative to the root while git read them from the subdirectory,
# so a change outside it reached the judge as nothing, and the gate allowed the push unjudged and
# silent, exactly like one it had approved.
W="$(mk_repo)"; seed_source "$W"; mkdir -p "$W/docs"
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W/docs" "git push"
want_code 2 "a push from a subdirectory is still judged"
if grep -q 'def area' "$JUDGE_IN" 2>/dev/null; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: a push from a subdirectory sent the judge nothing of the change outside it"; fi

# --- the record of what the gate did (claude-config#1075) ------------------------------------------
# One row per push the gate reaches, read back by lib/push-gate-report.py. Column 3 is the gate,
# 4 the outcome, 6 the commit, 7 the tool call, 8 the model, 14 the detail.
row_of() { awk -F '\t' -v id="$1" '$7 == id' "$LEDGER" 2>/dev/null | tail -1; }
col() { printf '%s' "$1" | awk -F '\t' -v n="$2" '{ print $n }'; }
want_row() {   # <call id> <outcome> <label> [detail pattern]
  local r; r="$(row_of "$1")"
  if [ "$(col "$r" 3)" = simplify ] && [ "$(col "$r" 4)" = "$2" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $3: expected a simplify row with outcome $2, got [$r]"; fi
  if [ -n "${4:-}" ]; then
    if grep -Eq "$4" <<< "$(col "$r" 14)"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $3: the row's detail did not match /$4/: [$(col "$r" 14)]"; fi
  fi
}

W="$(mk_repo)"; seed_source "$W"
HK_ID=rec-block STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
want_row rec-block block "a block is recorded with what it flagged" 'unused.*unused import sys'
head_blocked="$(git -C "$W" rev-parse HEAD)"
if [ "$(col "$(row_of rec-block)" 6)" = "$head_blocked" ] && [ "$(col "$(row_of rec-block)" 8)" = haiku ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: the block row does not name the commit and the model: [$(row_of rec-block)]"; fi
HK_ID=rec-override run_hook "$W" "SKIP_SIMPLIFY_CHECK=1 git push"
want_code 0 "an override still allows"
want_silent "an override still allows, silently"
want_row rec-override override "an override is recorded"
if [ "$(col "$(row_of rec-override)" 6)" = "$head_blocked" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: the override row does not name the commit it let through, so it cannot be matched to the block: [$(row_of rec-override)]"; fi

# A block of an add, commit and push chain is matched to the override of the SAME content even when
# the commit was then made on its own, because both carry the tree the push delivers (column 15),
# never the commit the chain stood on before its own commit ran (merge review of #1109).
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'import sys\n\ndef chain_area(w, h):\n    return w * h\n' > lib/chain.py ) >/dev/null 2>&1
HK_ID=rec-chain-block STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git add lib/chain.py && git commit -m chain && git push"
want_row rec-chain-block block "a block of a commit chain is recorded"
# Working out that tree must never stage anything in the real index.
if [ "$(git -C "$W" status --porcelain -- lib/chain.py)" = "?? lib/chain.py" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: recording the tree changed the real index: [$(git -C "$W" status --porcelain)]"; fi
( cd "$W" && git add lib/chain.py && git commit -qm chain ) >/dev/null 2>&1
HK_ID=rec-chain-override run_hook "$W" "SKIP_SIMPLIFY_CHECK=1 git push"
want_row rec-chain-override override "the override after the commit is recorded"
tree_blocked="$(col "$(row_of rec-chain-block)" 15)"; tree_overridden="$(col "$(row_of rec-chain-override)" 15)"
if [ -n "$tree_blocked" ] && [ "$tree_blocked" = "$tree_overridden" ] && [ "$tree_overridden" = "$(git -C "$W" rev-parse 'HEAD^{tree}')" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: the chain's block and the later override of the same content carry different trees: [$tree_blocked] [$tree_overridden]"; fi
# And the commit the chain stood on is not what it delivers, so it is not the key.
if [ "$(col "$(row_of rec-chain-block)" 6)" != "$(git -C "$W" rev-parse HEAD)" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: the fixture did not make the commit separately, so it proves nothing"; fi

W="$(mk_repo)"; seed_source "$W"
HK_ID=rec-pass STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"findings\":[]}","duration_ms":4200,"total_cost_usd":0.0123}' run_hook "$W" "git push"
want_row rec-pass pass "a pass is recorded"
if [ "$(col "$(row_of rec-pass)" 10)" = 4200 ] && [ "$(col "$(row_of rec-pass)" 11)" = 0.0123 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: the pass row does not carry the judge's own time and cost: [$(row_of rec-pass)]"; fi

W="$(mk_repo)"; seed_source "$W"
HK_ID=rec-open STUB_CLAUDE_OUT='{"result":"sure, looks fine"}' run_hook "$W" "git push"
want_row rec-open failopen "a fail open is recorded with its reason" 'not readable JSON'

W="$(mk_repo)"
( cd "$W" && printf 'words only\n' > notes.md && git add notes.md && git commit -qm docs ) >/dev/null 2>&1
HK_ID=rec-nosource run_hook "$W" "git push"
want_row rec-nosource nosource "a push with no source is recorded"

HK_ID=rec-notpush run_hook "$W" "git status"
if [ -z "$(row_of rec-notpush)" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: a command that is not a push was recorded"; fi

# A payload that does not parse is not known to be a push, so it fails open without a row.
rows_before="$(wc -l < "$LEDGER" 2>/dev/null || echo 0)"
printf 'this is not json' | env PATH="$PATH_STUB" bash "$HOOK" 2>/dev/null
if [ "$(wc -l < "$LEDGER" 2>/dev/null || echo 0)" = "$rows_before" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: a payload that did not parse was recorded as a push"; fi

# No CLI: the push is recorded as a fail open, and with no model, since no judge was ever called.
W="$(mk_repo)"; seed_source "$W"
HK_ID=rec-nocli run_hook "$W" "git push" "$PATH_NOCLAUDE"
want_row rec-nocli failopen "a missing judge is recorded" 'no claude CLI'
if [ -z "$(col "$(row_of rec-nocli)" 8)" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: a judge that never ran is recorded with a model, so it counts as a call: [$(row_of rec-nocli)]"; fi

# A record that cannot be written is said, never swallowed, and never turns a pass into a block.
W="$(mk_repo)"; seed_source "$W"
printf 'not a directory\n' > "$TMPROOT/ledger-file"
PUSH_GATE_LEDGER_DIR="$TMPROOT/ledger-file" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git push"
want_allowed_notice "an unwritable record does not block the push" "allowed this push \(pass\), but its record could not be written"
want_stderr "allowed this push \(pass\), but its record could not be written" "an unwritable record is said"

# --- an "unused" finding is checked against the WHOLE file, not the diff (claude-config#1722) --------
# On 2026-10-25 in bidspoke the judge called GOOGLE_PRODUCTS "newly imported but no longer used"
# because the diff replaced one of its uses, while an unchanged line further down the file, which the
# diff never showed, still built a dropdown from it; removing the import would have broken the build.
# A finding naming its file and symbol is withdrawn when the pushed file names that symbol on another
# line as well, since the judge could not have seen that use. This fixture is that case: the base
# (already on the remote) imports the name and uses it twice; the push replaces the first use only.
seed_display() {   # $1 = repo; the base is pushed, the change is left for the caller to commit or not
  (
    cd "$1" || exit 1
    mkdir -p lib
    {
      printf 'from products import GOOGLE_PRODUCTS\n\n\ndef label(p):\n    return GOOGLE_PRODUCTS[p]\n'
      for k in 1 2 3 4 5 6 7 8 9 10 11 12; do printf 'filler_%s = %s\n' "$k" "$k"; done
      printf '\n\ndef options():\n    return [p for p in GOOGLE_PRODUCTS]\n'
    } > lib/display.py
    git add lib/display.py
    git commit -qm "display"
    git push -q
    # The change: the import gains a helper, and only the first use is replaced by it. An unused
    # import os comes with it, named on one line only, beside a name merely CONTAINING os.
    {
      printf 'import os\nfrom products import GOOGLE_PRODUCTS, google_product_of\n\n\ndef label(p):\n    return google_product_of(p)\n'
      for k in 1 2 3 4 5 6 7 8 9 10 11 12; do printf 'filler_%s = %s\n' "$k" "$k"; done
      printf 'cost = 1\n\n\ndef options():\n    return [p for p in GOOGLE_PRODUCTS]\n'
    } > lib/display.py
  ) >/dev/null 2>&1
}
commit_display() { ( cd "$1" && git add lib/display.py && git commit -qm "use google_product_of" ) >/dev/null 2>&1; }
F_GP='{\"summary\":\"[unused] lib/display.py: GOOGLE_PRODUCTS is newly imported but no longer used\",\"kind\":\"unused\",\"file\":\"lib/display.py\",\"symbol\":\"GOOGLE_PRODUCTS\"}'
F_OS='{\"summary\":\"unused import os in lib/display.py\",\"kind\":\"unused\",\"file\":\"lib/display.py\",\"symbol\":\"os\"}'
verdict_of() { printf '{"result":"{\\"verdict\\":\\"block\\",\\"findings\\":[%s]}"}' "$1"; }

W="$(mk_repo)"; seed_display "$W"; commit_display "$W"
HK_ID=rec-1722-withdrawn STUB_CLAUDE_OUT="$(verdict_of "$F_GP")" run_hook "$W" "git push"
want_code 0 "#1722 an unused finding whose symbol the file still uses elsewhere does not block"
want_silent "#1722 and the push goes through in silence"
want_row rec-1722-withdrawn pass "#1722 it is recorded as a pass" 'withdrawn.*GOOGLE_PRODUCTS'

W="$(mk_repo)"; seed_display "$W"; commit_display "$W"
STUB_CLAUDE_OUT="$(verdict_of "$F_GP,$F_OS")" run_hook "$W" "git push"
want_code 2 "#1722 a true unused finding beside a withdrawn one still blocks"
want_stderr "unused import os" "#1722 the block names the finding that stands"
if grep -q 'no longer used' <<< "$(sed -n '/flagged:/,/^$/p' <<< "$ERR")"; then fail=$((fail+1)); echo "FAIL: #1722 the withdrawn finding is still listed among what blocks: [$ERR]"; else pass=$((pass+1)); fi
want_stderr "Withdrawn, because the file as pushed still names the symbol on another line" "#1722 and says a finding was withdrawn, and why"
if grep -q 'GOOGLE_PRODUCTS is newly imported' <<< "$(sed -n '/^Withdrawn/,/^$/p' <<< "$ERR")"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #1722 the withdrawn finding is not named under that heading: [$ERR]"; fi

# The same, decided from the working tree when the command commits first: the push delivers what
# the add takes, which no commit holds yet.
W="$(mk_repo)"; seed_display "$W"
STUB_CLAUDE_OUT="$(verdict_of "$F_GP")" run_hook "$W" "git add lib/display.py && git commit -m use && git push"
want_code 0 "#1722 in an add, commit and push chain the file is read as the add will commit it"

# Controls: what the file does NOT use elsewhere, or a finding naming no symbol or a file outside the
# push, still blocks exactly as before.
W="$(mk_repo)"; seed_source "$W"
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"block\",\"findings\":[{\"summary\":\"unused import sys in lib/calc.py\",\"kind\":\"unused\",\"file\":\"lib/calc.py\",\"symbol\":\"sys\"}]}"}' run_hook "$W" "git push"
want_code 2 "#1722 control: a symbol named on its own line only is still unused, and blocks"
W="$(mk_repo)"; seed_display "$W"; commit_display "$W"
STUB_CLAUDE_OUT="$(verdict_of '{\"summary\":\"GOOGLE_PRODUCTS unused\",\"kind\":\"unused\"}')" run_hook "$W" "git push"
want_code 2 "#1722 control: an unused finding naming no symbol is not second guessed"
STUB_CLAUDE_OUT="$(verdict_of '{\"summary\":\"GOOGLE_PRODUCTS unused\",\"kind\":\"unused\",\"file\":\"lib/elsewhere.py\",\"symbol\":\"GOOGLE_PRODUCTS\"}')" run_hook "$W" "git push"
want_code 2 "#1722 control: a file the push does not carry is not read"
STUB_CLAUDE_OUT="$(verdict_of '{\"summary\":\"options is dead\",\"kind\":\"dead-code\",\"file\":\"lib/display.py\",\"symbol\":\"GOOGLE_PRODUCTS\"}')" run_hook "$W" "git push"
want_code 2 "#1722 control: only an unused finding is checked this way"

# The judge is asked for the file and symbol, and told the diff is not the whole file.
W="$(mk_repo)"; seed_source "$W"
rm -f "$ARGS_FILE"
STUB_CLAUDE_ARGS="$ARGS_FILE" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git push"
if grep -q '"symbol"' "$ARGS_FILE" 2>/dev/null; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #1722 the rubric does not ask an unused finding for its symbol"; fi
if grep -qi 'lines the diff does not show' "$ARGS_FILE" 2>/dev/null; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #1722 the rubric does not tell the judge the diff is not the whole file"; fi

# With lib/two-base-readings.sh missing or damaged the gate refuses a push, naming the file,
# whatever its judge would say, and passes any other command in silence (claude-config#3906). The
# control is the same copy of the gate with the file whole, where the judge's answer is the gate's.
. "$DIR/lib/broken-readings-fixture.sh"
REAL_HOOK="$HOOK"
W_REFUSED="$(mk_repo)"; seed_source "$W_REFUSED"
W_ALLOWED="$(mk_repo)"; seed_source "$W_ALLOWED"
for state in whole $BRF_BROKEN; do
  HOOK="$(brf_copy "$DIR" simplify-before-push.sh "$state" "$TMPROOT/brf")"; made=$?
  if [ "$made" -eq 3 ]; then echo "SUITE-PART-UNMEASURED #3906 two readings file $state: this machine cannot hold the state (the file is still read with no permission to), so its rows were not run"; continue; fi
  if [ "$made" -ne 0 ]; then fail=$((fail+1)); echo "FAIL: #3906 two readings file $state: fixture: the state could not be made"; continue; fi
  JUDGE_IN="$TMPROOT/judge-stdin-brf-$state"; rm -f "$JUDGE_IN"
  STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W_REFUSED" "git push"
  want_code 2 "#3906 two readings file $state: a push the judge refuses is refused"
  if [ "$state" = whole ]; then
    want_stderr "unused import sys" "#3906 two readings file whole: control: the refusal is the judge's"
    if [ -e "$JUDGE_IN" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3906 two readings file whole: control: the judge was not asked, so its absence below would show nothing"; fi
    STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W_ALLOWED" "git push"
    want_code 0 "#3906 two readings file whole: control: a push the judge allows is allowed"
  else
    want_stderr "could not load .*/lib/two-base-readings\.sh" "#3906 two readings file $state: the refusal names the file"
    want_stderr "copying payload/hooks/lib/two-base-readings\.sh over it from the clone claude-sync runs from" "#3906 two readings file $state: the refusal says how to put the file back"
    case "$ERR" in
      *"Reinstall the hooks with claude-sync pull"*) fail=$((fail+1)); echo "FAIL: #3906 two readings file $state: the refusal names a pull, which can leave a file missing or changed here as it is, as what puts it back" ;;
      *) pass=$((pass+1)) ;;
    esac
    if [ ! -e "$JUDGE_IN" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3906 two readings file $state: the judge was asked about a push the gate cannot judge under each reading of its base"; fi
    STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W_ALLOWED" "git push"
    want_code 2 "#3906 two readings file $state: a push the judge allows is refused too"
    want_stderr "could not load .*/lib/two-base-readings\.sh" "#3906 two readings file $state: that refusal names the file too"
  fi
  run_hook "$W_ALLOWED" "ls -la"
  want_code 0 "#3906 two readings file $state: a command that is not a push passes"
  if [ -z "$OUT$ERR" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3906 two readings file $state: the gate said something on a command that is not a push: [$OUT] [$ERR]"; fi
  # The gate takes for a push only what it takes for one with the file whole.
  seen=0; told=""
  while IFS=$'\t' read -r verdict what; do
    case "$verdict" in
      ok) pass=$((pass+1)); seen=$((seen + 1)) ;;
      bad) fail=$((fail+1)); echo "FAIL: #3906 two readings file $state: $what"; seen=$((seen + 1)) ;;
      ran) told="$what" ;;
    esac
  done <<< "$(BRF_PATH="$PATH_STUB" brf_calls "$HOOK" "$state" "$TMPROOT/brf-calls" SKIP_SIMPLIFY_CHECK)"
  if [ "$seen" -gt 0 ] && [ "$seen" = "$told" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3906 two readings file $state: the calls that hold the word push were not all answered: $seen read, and the fixture ran [$told]"; fi
done
# The override is read from the command there, as it is with the file whole.
if HOOK="$(brf_copy "$DIR" simplify-before-push.sh missing "$TMPROOT/brf")"; then
  STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W_REFUSED" "SKIP_SIMPLIFY_CHECK=1 git push"
  want_code 0 "#3906 two readings file missing: the gate's override still passes the push"
else
  fail=$((fail+1)); echo "FAIL: #3906 two readings file missing: fixture: the state could not be made for the override row"
fi
# Beside a lib/push-scope.sh that loads and defines nothing, the call is still read: its text decides.
if HOOK="$(brf_copy "$DIR" simplify-before-push.sh scope-empty "$TMPROOT/brf")"; then
  STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W_ALLOWED" "git push"
  want_code 2 "#3906 two readings file missing beside an empty lib/push-scope.sh: a push is refused"
  want_stderr "could not load .*/brf/scope-empty/lib/two-base-readings\.sh" "#3906 two readings file missing beside an empty lib/push-scope.sh: the refusal names the file"
  run_hook "$W_ALLOWED" "ls -la"
  want_code 0 "#3906 two readings file missing beside an empty lib/push-scope.sh: a command that is not a push passes"
  STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W_REFUSED" "SKIP_SIMPLIFY_CHECK=1 git push"
  want_code 0 "#3906 two readings file missing beside an empty lib/push-scope.sh: the gate's override still passes the push"
else
  fail=$((fail+1)); echo "FAIL: #3906 two readings file missing beside an empty lib/push-scope.sh: fixture: the state could not be made"
fi
HOOK="$REAL_HOOK"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
