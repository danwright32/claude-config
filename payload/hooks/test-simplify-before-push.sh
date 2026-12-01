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
# With one reading the gate runs once, and that run is stopped at the same 120 seconds (a setting,
# not measured), never at the registered limit, which holds two runs.
W="$(mk_repo)"; seed_source "$W"
HOOK_TESTS_RUNNING=1 PS_BASE_SPENT=118 run_hook "$W" "git push" "$HANG_DIR:$PATH_STUB"
want_code 2 "#3906 one run: with one reading, a run whose judge never answers is stopped at the time one run may take, and the push refused"
want_stderr "this gate did not finish in the 120 seconds one run of it may take and was stopped, so the push was not judged" "#3906 one run: the refusal is the gate's, naming the seconds"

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
