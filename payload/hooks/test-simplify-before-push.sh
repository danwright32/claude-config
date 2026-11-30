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

# --- claude-config#3908: nothing set in the checkout answers for git in the merge that sets main apart
# The pushed commit and main each changed lib/nine.js, the merge of main is clean, and the line to
# judge is in a commit of the branch's own that was never pushed. A merge driver set in the
# checkout that writes the pushed file must not change which lines the judge is shown: without it
# the judge is shown the branch's own line, and with it the push is refused with the driver named
# and the judge is not asked.
. "$DIR/lib/merged-main-fixture.sh"
OWN_SOURCE='export const own = 22; // OWN_SOURCE_MARK'
JUDGE_IN="$TMPROOT/judge-stdin-3908"
W="$(mk_repo)"; mmf_both_in "$W" lib/nine.js "$OWN_SOURCE"
if mmf_both_built "$W" lib/nine.js "$OWN_SOURCE"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3908 fixture: the branch's own line must be in lib/nine.js, which both sides changed, through one clean merge"; fi
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
want_code 2 "#3908 control: a finding in the branch's own unpushed commit, in a file both sides changed, is refused"
if [ -f "$JUDGE_IN" ] && grep -q "OWN_SOURCE_MARK" "$JUDGE_IN"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3908 control: the judge was not shown the branch's own line (or never asked)"; fi
cp "$JUDGE_IN" "$JUDGE_IN.plain" 2>/dev/null
mmf_pushed_file_driver "$W" lib/nine.js
if mmf_driver_answers "$W" lib/nine.js; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3908 fixture: the merge driver must make git's plain merge hold the pushed file"; fi
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
want_code 2 "#3908 the same push is refused with a merge driver set that writes the pushed file into the merge"
# The checkout's merge is then not the one worked out alone, so the gate judges from neither: it
# refuses outright and names the setting, and the judge is never asked (claude-config#3939).
want_stderr "PUSH BLOCKED: This checkout does not merge as git merges from the repository's objects alone" "#3939 and the refusal says this checkout does not merge as the objects alone do"
want_stderr "a merge driver \(merge\.pushedfile\.driver\)" "#3939 and names the merge driver"
want_stderr "Files the two merges give differently: lib/nine\.js" "#3939 and the file the two merges give differently"
want_stderr "then push again" "#3939 and what to do"
if [ ! -e "$JUDGE_IN" ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3939 with the merge driver set the judge was asked, though the gate has no start to judge from"; fi
# An override typed on the command does not lift this refusal: the gate reads the range before it
# reads the override, and the range is where the refusal is.
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "SKIP_SIMPLIFY_CHECK=1 git push"
want_code 2 "#3939 the merge driver, and the gate's override on the command: the push is refused all the same"
want_stderr "a merge driver \(merge\.pushedfile\.driver\)" "#3939 with the override on the command the refusal is the same one"
# Main's line is read from the repository the gate reads, so the absence below and the control
# after it search for one text, and a fixture reworded later moves both.
MAIN_LINE="$(sed -n 9p "$W/lib/nine.js" 2>/dev/null)"
PUSHED_NINE="$(git -C "$W" show '@{u}:lib/nine.js' 2>/dev/null)"
if [ -n "$MAIN_LINE" ] && [ -n "$PUSHED_NINE" ] && [ "$MAIN_LINE" != "$(sed -n 9p <<< "$PUSHED_NINE")" ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3908 fixture: line 9 of lib/nine.js must be a line the merge of main brought, which the pushed commit does not hold"; fi
# With nothing set, main's line is set apart: the judge of the first run above was not shown it.
if [ -f "$JUDGE_IN.plain" ] && ! grep -qF "$MAIN_LINE" "$JUDGE_IN.plain"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3908 with nothing set the judge was shown main's line, which should be set apart (or the judge was never asked)"; fi
# With the driver set the refusal quotes no line of main's as the branch's.
if [ -n "$MAIN_LINE" ] && ! grep -qF "$MAIN_LINE" <<< "$ERR"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3939 with the merge driver set the refusal quoted main's line: [$ERR]"; fi
# Where git cannot be asked alone for the merge, the same push with nothing set is refused
# outright, in words that name the state, and the judge is never asked: no start standing in for
# the merge is built for it to be shown lines from (claude-config#3939).
unasked_simplify() {  # <state> : the last run_hook was refused for the state, and the judge not asked
  want_code 2 "#3939 $1: the push is refused"
  want_stderr "PUSH BLOCKED: This push merges" "#3939 $1: the refusal is the one for a merge git could not be asked alone for"
  want_stderr "$(mmf_unasked_words "$1")" "#3939 $1: and it names the state"
  want_stderr "then push again" "#3939 $1: and says what to do"
  if [ ! -e "$JUDGE_IN" ]; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3939 $1: the judge was asked, though the gate has no start to judge from"; fi
}
W="$(mk_repo)"; mmf_both_in "$W" lib/nine.js "$OWN_SOURCE"
if mmf_both_built "$W" lib/nine.js "$OWN_SOURCE"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3939 fixture: the history for the states where git cannot be asked alone must be built as the cases above build it"; fi
for ua_state in $MMF_UNASKED_STATES; do
  ua_bin="$(mmf_unasked_bin "$ua_state" "$TMPROOT/unasked-bin")"
  if [ -n "$ua_bin" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3939 $ua_state fixture: the stand in for the state could not be made"; fi
  rm -f "$JUDGE_IN"
  STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push" "$ua_bin:$PATH_STUB"
  unasked_simplify "$ua_state"
done
# The control: with git as installed the same push reaches the judge, and is refused on its finding.
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
want_code 2 "#3939 control: with git as installed the same push is judged, and refused on the finding"
if [ -f "$JUDGE_IN" ] && grep -q "OWN_SOURCE_MARK" "$JUDGE_IN"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3939 control: with git as installed the judge was not shown the branch's own line (or never asked)"; fi
W="$(GIT_DEFAULT_HASH=sha256 mk_repo)"; mmf_both_in "$W" lib/nine.js "$OWN_SOURCE"
if mmf_both_built "$W" lib/nine.js "$OWN_SOURCE" && [ "$(git -C "$W" rev-parse --show-object-format 2>/dev/null)" = sha256 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3939 fixture: a SHA-256 repository holding the same history"; fi
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
unasked_simplify sha256
# The control for that absence: the same history with no default branch known, where main's
# changes cannot be set apart, so the judge is shown main's line and the same search finds it.
W="$(mk_repo)"; mmf_both_in "$W" lib/nine.js "$OWN_SOURCE"
if mmf_both_built "$W" lib/nine.js "$OWN_SOURCE"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3908 control fixture: the history with no default branch must be built as the cases above build it"; fi
( cd "$W" && git remote set-head origin -d; git update-ref -d refs/remotes/origin/main; git update-ref -d refs/remotes/origin/master ) >/dev/null 2>&1
if git -C "$W" rev-parse --verify --quiet '@{u}' >/dev/null && ! git -C "$W" rev-parse --verify --quiet refs/remotes/origin/HEAD >/dev/null && ! git -C "$W" rev-parse --verify --quiet refs/remotes/origin/master >/dev/null && ! git -C "$W" rev-parse --verify --quiet refs/remotes/origin/main >/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3908 control fixture: the no default branch case lost its upstream or kept a default branch"; fi
rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$BLOCK_OUT" run_hook "$W" "git push"
want_code 2 "#3908 control: with no default branch known the push is still judged"
if [ -f "$JUDGE_IN" ] && [ -n "$MAIN_LINE" ] && grep -qF "$MAIN_LINE" "$JUDGE_IN"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3908 control: main's line is not in what the judge is shown when main's changes are not set apart, so its absence above proves nothing"; fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
