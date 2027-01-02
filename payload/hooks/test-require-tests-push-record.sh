#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/require-tests-before-push.sh"
. "$DIR/lib/require-tests-suite-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/require-tests-suite-harness.sh is missing, so there is no stand in reviewer, scratch repository or gate call to run the cases with. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

W="$(mk_repo)"
( cd "$W" && mkdir -p lib tests && printf 'const a = 1;\n' > lib/a.js \
    && printf 'test("a", () => {});\n' > tests/a.test.js \
    && git add lib/a.js tests/a.test.js && git commit -qm base && git push -q \
    && printf 'const a = 2;\n' > lib/a.js && printf 'test("a2", () => {});\n' > tests/a.test.js ) >/dev/null 2>&1
run_hook "$W" "git add lib/a.js && git commit -m 'x' && git push"
want_code 2 "an add naming only the source does not count the test it leaves behind"
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' \
  run_hook "$W" "git add lib/a.js tests/a.test.js && git commit -m 'x' && git push"
want_code 0 "and naming the test as well counts it"

W="$(mk_repo)"; seed_source_only "$W"
( cd "$W" && git push -q ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 0 "a push level with its upstream does not re-judge the last pushed commit"
want_silent "a push level with its upstream does not re-judge the last pushed commit"

ARGS_FILE="$TMPROOT/judge-args"
TIMEOUT_STUB_DIR="$TMPROOT/timeout-stub"; mkdir -p "$TIMEOUT_STUB_DIR"
printf '#!/usr/bin/env bash\nshift\nexec "$@"\n' > "$TIMEOUT_STUB_DIR/timeout"; chmod +x "$TIMEOUT_STUB_DIR/timeout"
for judge_path in "$PATH_STUB" "$TIMEOUT_STUB_DIR:$PATH_STUB"; do
  case "$judge_path" in "$TIMEOUT_STUB_DIR"*) how="with a timeout binary" ;; *) how="without a timeout binary" ;; esac
  rm -f "$ARGS_FILE" "$ARGS_FILE.mds" "$ARGS_FILE.mods"
  W="$(mk_repo)"; seed_source_and_test "$W"
  CLAUDE_CODE_PLUGIN_DIRS="$TMPROOT/a-mod" STUB_CLAUDE_MODS="$ARGS_FILE.mods" \
  STUB_CLAUDE_ARGS="$ARGS_FILE" STUB_CLAUDE_MDS="$ARGS_FILE.mds" STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' \
    run_hook "$W" "git push" "$judge_path"
  if [ -f "$ARGS_FILE" ] && grep -qx -- '--setting-sources' "$ARGS_FILE" \
     && [ "$(grep -A1 -x -- '--setting-sources' "$ARGS_FILE" | sed -n 2p)" = "" ] \
     && [ "$(grep -A1 -x -- '--setting-sources' "$ARGS_FILE" | wc -l | tr -d ' ')" = "2" ]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1)); echo "FAIL: the judge $how is not launched with --setting-sources \"\" (flags: $(grep -- '^--' "$ARGS_FILE" 2>/dev/null | tr '\n' ' ' || echo 'judge never ran'))"
  fi
  if [ "$(cat "$ARGS_FILE.mds" 2>/dev/null)" = "1" ]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1)); echo "FAIL: the judge $how is not launched with CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 (it saw: $(cat "$ARGS_FILE.mds" 2>/dev/null || echo 'judge never ran'))"
  fi
  if [ "$(cat "$ARGS_FILE.mods" 2>/dev/null)" = "unset" ]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1)); echo "FAIL: the judge $how loads the session's mods (CLAUDE_CODE_PLUGIN_DIRS was: $(cat "$ARGS_FILE.mods" 2>/dev/null || echo 'judge never ran'))"
  fi
done

W="$(mk_repo)"
( cd "$W" && mkdir -p lib tests \
    && printf 'export const wind = () => 1;\n' > lib/wind.js \
    && printf 'test("wind_marker_case", () => {});\n' > tests/wind.test.js \
    && printf 'export const stray_untracked = 2;\n' > lib/stray.js ) >/dev/null 2>&1
JUDGE_IN="$TMPROOT/judge-new-files"; rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT="$PASS_JSON" \
  run_hook "$W" "git add lib/wind.js tests/wind.test.js && git commit -m wind && git push"
want_code 0 "a chain adding a new source and its new test is judged"
if grep -q 'wind_marker_case' "$JUDGE_IN" 2>/dev/null; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: the new test file in the commit never reached the judge"; fi
if grep -q 'export const wind' "$JUDGE_IN" 2>/dev/null; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: the new source file in the commit never reached the judge"; fi
if grep -q 'stray_untracked' "$JUDGE_IN" 2>/dev/null; then fail=$((fail+1)); echo "FAIL: an untracked file the commit does not take was shown to the judge"; else pass=$((pass+1)); fi

W="$(mk_repo)"
( cd "$W" && mkdir -p lib tests \
    && printf 'export async function load() {\n  try { return await fetchIt() } catch (e) { report(e); throw e }\n}\n' > lib/load.js \
    && printf 'const options = ["Fail the run", "Skip"];\nexport const pick = (i) => options[i];\n' > lib/options.js \
    && printf 'test("labels", () => { expect(pick(0)).toBe("Fail the run"); stats({ retries_assumed: 2 }); });\n' > tests/options.test.js \
    && git add lib tests && git commit -qm "load and options" ) >/dev/null 2>&1
JUDGE_IN="$TMPROOT/judge-failure-files"; rm -f "$JUDGE_IN"; rm -f "$TMPROOT/judge-failure-args"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_ARGS="$TMPROOT/judge-failure-args" STUB_CLAUDE_OUT="$PASS_JSON" \
  run_hook "$W" "git push"
want_code 0 "a push with a catch and a failure worded label is judged"
fh_line="$(grep -A3 '^FAILURE HANDLING FILES' "$JUDGE_IN" 2>/dev/null)"
case "$fh_line" in
  *lib/load.js*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: the judge was not told lib/load.js handles failure (got: [$fh_line])" ;;
esac
case "$fh_line" in
  *options*) fail=$((fail+1)); echo "FAIL: a label reading 'Fail the run' was listed as failure handling: [$fh_line]" ;;
  *) pass=$((pass+1)) ;;
esac
if grep -q 'FAILURE HANDLING FILES' "$TMPROOT/judge-failure-args" 2>/dev/null \
   && grep -q 'never makes a change error handling' "$TMPROOT/judge-failure-args" 2>/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: the rubric's failure path SPECIAL CASE does not point the judge at the FAILURE HANDLING FILES list"; fi

W="$(mk_repo)"; seed_source_and_test "$W"; mkdir -p "$W/docs"
JUDGE_IN="$TMPROOT/judge-subdir"; rm -f "$JUDGE_IN"
STUB_CLAUDE_STDIN="$JUDGE_IN" STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"block\",\"changes\":[],\"missing\":[\"the add change\"]}"}' \
  run_hook "$W/docs" "git push"
want_code 2 "a push from a subdirectory is still judged"
if grep -q 'return a + b' "$JUDGE_IN" 2>/dev/null && grep -q 'toBe(3)' "$JUDGE_IN" 2>/dev/null; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: a push from a subdirectory did not show the judge the source and test outside it"; fi

TO_DIR="$TMPROOT/timeout-124"; mkdir -p "$TO_DIR"
printf '#!/usr/bin/env bash\ncat >/dev/null\nexit 124\n' > "$TO_DIR/timeout"; chmod +x "$TO_DIR/timeout"
W="$(mk_repo)"; seed_source_and_test "$W"
run_hook "$W" "git push" "$TO_DIR:$PATH_STUB"
want_allowed_notice "judge timed out"
want_stderr "timed out after 90s" "judge timed out"

W="$(mk_repo)"; seed_source_only "$W"
HK_ID=t-untested run_hook "$W" "git push"
want_row t-untested untested "a push with source and no test is recorded"
HK_ID=t-override run_hook "$W" "SKIP_TEST_CHECK=1 git push"
want_row t-override override "an override is recorded"
W="$(mk_repo)"; seed_source_and_test "$W"
HK_ID=t-block STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"block\",\"changes\":[],\"missing\":[\"the add change\"]}"}' run_hook "$W" "git push"
want_row t-block block "a judged block is recorded with what it named" 'the add change'
if [ "$(col "$(row_of t-block)" 8)" = sonnet ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: the block row does not name the model: [$(row_of t-block)]"; fi
HK_ID=t-pass STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_row t-pass pass "a judged pass is recorded"
HK_ID=t-open STUB_CLAUDE_OUT='{"is_error":true,"result":"boom"}' run_hook "$W" "git push"
want_row t-open failopen "a fail open is recorded with its reason" 'error envelope'
W="$(mk_repo)"
( cd "$W" && printf 'nothing but words\n' > notes.md && git add notes.md && git commit -qm docs ) >/dev/null 2>&1
HK_ID=t-nosource run_hook "$W" "git push"
want_row t-nosource nosource "a push with no source is recorded"

W="$(mk_repo)"; seed_source_and_test "$W"
printf 'not a directory\n' > "$TMPROOT/ledger-file"
PUSH_GATE_LEDGER_DIR="$TMPROOT/ledger-file" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_allowed_notice "an unwritable record does not block the push" "allowed this push \(pass\), but its record could not be written"

mk_net_push() {
  (
    cd "$1" || exit 1
    mkdir -p lib tests
    printf 'export const s = 1;\n' > lib/shared.js; git add lib/shared.js; git commit -qm "net base"; git push -q
    printf 'export const o = 1;\n' > lib/own1.js; printf 'test("o", () => { expect(o).toBe(1); });\n' > tests/own1.test.js
    git add lib/own1.js tests/own1.test.js; git rm -q lib/shared.js; git commit -qm "NET_REMOVE_SUBJECT remove shared"
    eval "$2"
  ) >/dev/null 2>&1
}
held_rules "NOTHING_MATCHES=none"
JUDGE_LOG="$TMPROOT/judge-log-3901-back"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_net_push "$W" 'printf "export const back = 1;\n" > lib/shared.js'
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" \
  run_hook "$W" "git add lib/shared.js && git commit -m readd && git push"
shown "+export const back = 1;" "(control) the file the command adds back is in the code shown"
if grep -qxF -- "${NOTE_3901%%$'\n'*}" "$JUDGE_LOG/call.1" 2>/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3901 the note is not shown, whole, where the command adds back a file the push removed"; fi
listed "lib/shared.js" "a file an earlier commit removed and the command adds back"
unshown "lib/shared.js (deleted)" "a file the push ends with is not marked deleted"
listed "lib/own1.js" "the other file of that push"
JUDGE_LOG="$TMPROOT/judge-log-3901-net"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_net_push "$W" 'printf "t\n" > lib/tmp.js; git add lib/tmp.js; git commit -qm "NET_ADD_SUBJECT add tmp"; git rm -q lib/tmp.js'
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git commit -m drop && git push"
want_code 0 "#3901 a push whose net change cannot be listed is still judged, and passes"
shown "NET_ADD_SUBJECT" "the subject is shown where the net change cannot be listed"
note_absent "a file a commit adds and the command removes"
if [ -z "$OUT" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3901 a pass where the net change cannot be listed should say nothing, got [$OUT]"; fi
case "$(ledger_last 14)" in
  "no note on the commit subjects (the code this gate reads and the tree this push delivers do not change the same paths)"*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: #3901 the record of a push whose net change cannot be listed should say so, got [$(ledger_last 14)]" ;;
esac
JUDGE_LOG_NET="$JUDGE_LOG"; JUDGE_LOG="$TMPROOT/judge-log-3901-net-oldlib"; mkdir -p "$JUDGE_LOG"
HOOK_NOW="$HOOK"; HOOK="$OLD_LIB_HOOKS/${HOOK##*/}"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git commit -m drop && git push"
HOOK="$HOOK_NOW"
if [ -s "$JUDGE_LOG/call.1" ] && cmp -s "$JUDGE_LOG/call.1" "$JUDGE_LOG_NET/call.1"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3901 a push whose net change cannot be listed should hand the judge the input it had before there was a note, byte for byte"; fi
JUDGE_LOG="$TMPROOT/judge-log-3901-wide"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_net_push "$W" 'printf "export const w = 2;\n" > lib/own2.js; printf "test(\"w\", () => { expect(w).toBe(2); });\n" > tests/own2.test.js; printf "echo stray\n" > stray.sh'
WIDE_CMD='git add $(echo lib/own2.js tests/own2.test.js) && git commit -m w && git push'
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "$WIDE_CMD"
want_code 0 "#3901 a push whose git add cannot be read is still judged, and passes"
shown "+export const w = 2;" "(control) the file the unread git add names is in the code shown"
note_absent "a git add the gate cannot read"
if [ -z "$OUT" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3901 a pass where the git add cannot be read should say nothing, got [$OUT]"; fi
case "$(ledger_last 14)" in
  "no note on the commit subjects (the git add in this command could not be read, so the paths its commit takes are not known)"*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: #3901 the record of a push whose git add cannot be read should say so, got [$(ledger_last 14)]" ;;
esac
JUDGE_LOG_WIDE="$JUDGE_LOG"; JUDGE_LOG="$TMPROOT/judge-log-3901-wide-oldlib"; mkdir -p "$JUDGE_LOG"
HOOK_NOW="$HOOK"; HOOK="$OLD_LIB_HOOKS/${HOOK##*/}"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "$WIDE_CMD"
HOOK="$HOOK_NOW"
if [ -s "$JUDGE_LOG/call.1" ] && cmp -s "$JUDGE_LOG/call.1" "$JUDGE_LOG_WIDE/call.1"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3901 a push whose git add cannot be read should hand the judge the input it had before there was a note, byte for byte"; fi
JUDGE_LOG="$TMPROOT/judge-log-3901-onepath"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_net_push "$W" 'printf "export const t = 2;\n" > lib/two.js; printf "test(\"t\", () => { expect(t).toBe(2); });\n" > tests/two.test.js; git add lib/two.js tests/two.test.js; printf "export const later = 3;\n" >> lib/own1.js'
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git commit lib/own1.js -m only && git push"
note_shown "the note and the heading where a commit of one named path leaves staged files behind"
listed "lib/two.js" "(control) the staged file the commit of one named path does not take is in what the gate read"
JUDGE_LOG="$TMPROOT/judge-log-3901-revert"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_net_push "$W" 'printf "echo x\n" > exp.sh; git add exp.sh; git commit -qm "REVERTED_SUBJECT an experiment"'
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git revert --no-edit HEAD && git push"
note_shown "the note and the heading where the command reverts a commit before it pushes"
listed "exp.sh" "(control) the file of the commit the command reverts is in what the gate read"
JUDGE_LOG="$TMPROOT/judge-log-3901-delete"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_net_push "$W" 'git push -q origin "HEAD~1:refs/heads/other"'
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push origin --delete other"
note_shown "the note and the heading where the push deletes another branch"
listed "lib/own1.js" "(control) the checked out branch's file is in what the gate read of a push that deletes another branch"
if [ "$(grep -c 'THIS PUSH CHANGES' "$JUDGE_LOG/call.1" 2>/dev/null)" = 0 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3901 a push that deletes another branch: the judge is handed a line that names the list as what this push changes"; fi
JUDGE_LOG="$TMPROOT/judge-log-3901-markname"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_net_push "$W" 'printf "export const z = 1;\n" > "lib/zed.js (deleted)"; git add lib; git commit -qm "MARK_NAME_SUBJECT an odd name"'
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#3901 a push with a file named like the deleted mark is still judged, and passes"
shown "MARK_NAME_SUBJECT" "the subject is shown where a file is named like the deleted mark"
note_absent "a new file named like the deleted mark"
if [ -z "$OUT" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3901 a pass with a file named like the deleted mark should say nothing, got [$OUT]"; fi
case "$(ledger_last 14)" in
  "no note on the commit subjects (a path in this range is named like one of the marks of the list)"*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: #3901 the record of a push with a file named like the deleted mark should say so, got [$(ledger_last 14)]" ;;
esac
JUDGE_LOG_MARK="$JUDGE_LOG"; JUDGE_LOG="$TMPROOT/judge-log-3901-markname-oldlib"; mkdir -p "$JUDGE_LOG"
HOOK_NOW="$HOOK"; HOOK="$OLD_LIB_HOOKS/${HOOK##*/}"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
HOOK="$HOOK_NOW"
if [ -s "$JUDGE_LOG/call.1" ] && cmp -s "$JUDGE_LOG/call.1" "$JUDGE_LOG_MARK/call.1"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3901 a push with a file named like the deleted mark should hand the judge the input it had before there was a note, byte for byte"; fi
JUDGE_LOG="$TMPROOT/judge-log-3901-markname-never"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_net_push "$W" 'mkdir -p zz; printf "echo run\n" > "zz/run.sh (never shown: a generated, lock or image file)"; git add zz; git commit -qm "MARK_NAME_SUBJECT an odd script name"'
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
note_absent "a new file named like the never shown mark"
case "$(ledger_last 14)" in
  "no note on the commit subjects (a path in this range is named like one of the marks of the list)"*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: #3901 the record of a push with a file named like the never shown mark should say so, got [$(ledger_last 14)]" ;;
esac
mark_more_n=0
mark_more_case() {
  local now old
  mark_more_n=$((mark_more_n+1))
  now="$TMPROOT/judge-log-3901-markmore-$mark_more_n"; old="$now-oldlib"; mkdir -p "$now" "$old"
  W="$(mk_repo)"; mk_net_push "$W" "$1"
  JUDGE_LOG="$now"
  STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "$2"
  want_code 0 "#3901 a push with $3 is still judged, and passes"
  note_absent "$3"
  if [ -z "$OUT" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3901 a pass with $3 should say nothing, got [$OUT]"; fi
  case "$(ledger_last 14)" in
    "no note on the commit subjects (a path in this range is named like one of the marks of the list)"*) pass=$((pass+1)) ;;
    *) fail=$((fail+1)); echo "FAIL: #3901 the record of a push with $3 should say so, got [$(ledger_last 14)]" ;;
  esac
  JUDGE_LOG="$old"; HOOK_NOW="$HOOK"; HOOK="$OLD_LIB_HOOKS/${HOOK##*/}"
  STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "$2"
  HOOK="$HOOK_NOW"
  if [ -s "$old/call.1" ] && cmp -s "$old/call.1" "$now/call.1"; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3901 a push with $3 should hand the judge the input it had before there was a note, byte for byte"; fi
}
mark_more_case 'printf "export const z = 1;\n" > "lib/zed.js (deleted) "; git add lib; git commit -qm "an odd name"' \
  "git push" "a new file whose name is the deleted mark and a space"
mark_more_case 'mkdir -p zz; printf "echo run\n" > "zz/run.sh (never shown: a generated, lock or image file) "; git add zz; git commit -qm "an odd script name"' \
  "git push" "a new file whose name is the never shown mark and a space"
mark_more_case 'printf "export const z = 1;\n" > "$(printf "lib/z\td.js (deleted)")"; git add lib; git commit -qm "an odd name"' \
  "git push" "a new file named like the deleted mark that git prints in quotes"
mark_more_case 'printf "export const z = 1;\n" > "lib/zed.js (deleted) "' \
  "git add -A && git commit -m odd && git push" "a file whose name is the deleted mark and a space that the command's commit takes"
mark_more_case 'mkdir -p zz; printf "echo old\n" > "zz/old.sh (deleted)"; git add zz; git commit -qm "an odd name"; git push -q; git rm -q "zz/old.sh (deleted)"; printf "export const p = 1;\n" > lib/own2.js; printf "test(\"p\", () => { expect(p).toBe(1); });\n" > tests/own2.test.js; git add lib tests; git commit -qm "remove the odd name"' \
  "git push" "a removed path whose name ends in the deleted mark"
mark_more_case 'printf "export const z = 1;\n" > "lib/zed.js (deleted)  "; git add lib; git commit -qm "an odd name"' \
  "git push" "a new file whose name is the deleted mark and two spaces"
mark_more_case 'mkdir -p zz; printf "echo run\n" > "$(printf "zz/ca\tfe.sh (never shown: a generated, lock or image file)")"; git add zz; git commit -qm "an odd script name"' \
  "git push" "a new file named like the never shown mark that git prints in quotes"
mark_more_case 'mkdir -p zz; printf "echo old\n" > "zz/old.sh (deleted) "; git add zz; git commit -qm "an odd name"; git push -q; git rm -q "zz/old.sh (deleted) "; printf "export const p = 1;\n" > lib/own2.js; printf "test(\"p\", () => { expect(p).toBe(1); });\n" > tests/own2.test.js; git add lib tests; git commit -qm "remove the odd name"' \
  "git push" "a removed path whose name is the deleted mark and a space"
JUDGE_LOG="$TMPROOT/judge-log-3901-markname-noblank"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_net_push "$W" 'printf "export const z = 1;\n" > "lib/zed.js(deleted)"; mkdir -p zz; printf "echo run\n" > "zz/run.sh(never shown: a generated, lock or image file)"; git add lib zz; git commit -qm "names with brackets"'
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
note_shown "(control) the note is shown where a name ends in a mark's bracket with no blank before it"
listed "lib/zed.js(deleted)" "(control) a name ending in the deleted mark's bracket with no blank before it"
listed "zz/run.sh(never shown: a generated, lock or image file)" "(control) a name ending in the never shown mark's bracket with no blank before it"

require_tests_suite_result
