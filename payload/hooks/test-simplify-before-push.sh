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
[ -n "${STUB_CLAUDE_MDS:-}" ] && printf '%s\n' "${CLAUDE_CODE_DISABLE_CLAUDE_MDS:-unset}" > "$STUB_CLAUDE_MDS"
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

# --- the judge runs isolated: no settings file, and the global config switched off ----------------
W="$(mk_repo)"; seed_source "$W"
rm -f "$ARGS_FILE" "$ARGS_FILE.mds"
STUB_CLAUDE_ARGS="$ARGS_FILE" STUB_CLAUDE_MDS="$ARGS_FILE.mds" STUB_CLAUDE_OUT="$PASS_OUT" run_hook "$W" "git push"
if grep -qx -- '--setting-sources' "$ARGS_FILE" 2>/dev/null \
   && [ "$(grep -A1 -x -- '--setting-sources' "$ARGS_FILE" | sed -n 2p)" = "" ] \
   && [ "$(grep -A1 -x -- '--setting-sources' "$ARGS_FILE" | wc -l | tr -d ' ')" = "2" ]; then
  pass=$((pass+1))
else
  fail=$((fail+1)); echo "FAIL: the judge is not launched with --setting-sources \"\" (flags: $(grep -- '^--' "$ARGS_FILE" 2>/dev/null | tr '\n' ' ' || echo 'judge never ran'))"
fi
if [ "$(cat "$ARGS_FILE.mds" 2>/dev/null)" = "1" ]; then
  pass=$((pass+1))
else
  fail=$((fail+1)); echo "FAIL: the judge is not launched with CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 (it saw: $(cat "$ARGS_FILE.mds" 2>/dev/null || echo 'judge never ran'))"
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
