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

LATER_ONLY="$TMPROOT/judge-log-later-only"; mkdir -p "$LATER_ONLY"
printf 'the first reading\n' > "$LATER_ONLY/call.1"
printf 'ONLY_A_LATER_READING_HOLDS_THIS\n' > "$LATER_ONLY/call.2"
if ( JUDGE_LOG="$LATER_ONLY"; fail=0; unshown "ONLY_A_LATER_READING_HOLDS_THIS" "a check of the check" >/dev/null; [ "$fail" = 1 ] ); then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #5703 (control) unshown passes text that a later reading was shown, so a leak into a later part of the code goes unseen"; fi

mk_cut_push() {
  (
    cd "$1" || exit 1
    mkdir -p lib tests zz
    { printf 'export function aa() { return 1; }\n'
      awk 'BEGIN { for (i = 0; i < 1400; i++) printf "export const filler_%04d = \"0123456789012345678901234567\";\n", i }'; } > lib/aa.js
    printf 'test("aa", () => { expect(aa()).toBe(1); });\n' > tests/aa.test.js
    git add lib/aa.js tests/aa.test.js; git commit -qm "CUT_BIG_SUBJECT a large tested file"
    printf 'rm -rf "$1"   # LATE_SCRIPT_CODE\n' > zz/tool.sh; printf 'lock\n' > yarn.lock
    git add zz/tool.sh yarn.lock; git rm -q README.md
    git commit -qm "CUT_LATE_SUBJECT make the tool delete its argument"
  ) >/dev/null 2>&1
}
held_rules "NOTHING_MATCHES=none"
JUDGE_LOG="$TMPROOT/judge-log-3901-cut"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_cut_push "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
shown "THE REST OF THE DIFF (everything that is not a test file; part " "(control) the code is past one reading, so it is shown in parts"
if grep -q "LATE_SCRIPT_CODE" "$JUDGE_LOG"/call.* 2>/dev/null; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #5703 the script's code past the first reading was shown to no reading"; fi
shown "CUT_LATE_SUBJECT" "the subject of the commit past the first reading is shown"
note_shown "the note is shown on a push whose code is read in parts"
listed "zz/tool.sh" "a script past the first reading, which no file list names"
listed "README.md (deleted)" "a file the push removes"
listed "yarn.lock (never shown: a generated, lock or image file)" "a file no gate shows"
listed "lib/aa.js" "the source file"
listed "tests/aa.test.js" "the test file"
unshown "and nothing else" "the note does not say the push changes nothing but what is shown"
held_rules "  - zz/tool.sh=zz/tool.sh has no test"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#3901 a judge that reads the list refuses an untested script past the first reading"

held_rules "NOTHING_MATCHES=none"
JUDGE_LOG="$TMPROOT/judge-log-3901-apart"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_merged_main "$W" own
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
unshown "BIG_MAIN_MARKER" "(control) the merge of main was set apart"
note_shown "the note is shown where a merge of main was set apart"
listed "lib/own.js" "the branch's own file beside a merge of main set apart"
JUDGE_LOG="$TMPROOT/judge-log-3901-first"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"
( cd "$W" && mkdir -p lib tests zz && printf 'export const p = 1;\n' > lib/pend.js \
    && printf 'test("p", () => { expect(p).toBe(1); });\n' > tests/pend.test.js && printf 'echo hi\n' > zz/pend.sh ) >/dev/null 2>&1
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" \
  run_hook "$W" "git add lib/pend.js tests/pend.test.js zz/pend.sh && git commit -m pend && git push"
if grep -qxF -- "${NOTE_3901%%$'\n'*}" "$JUDGE_LOG/call.1" 2>/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3901 the note is not shown, whole, where the command commits before it pushes"; fi
listed "zz/pend.sh" "a script the pending commit takes"
listed "lib/pend.js" "a source file the pending commit takes"

mk_long_list_push() {
  (
    cd "$1" || exit 1
    mkdir -p lib tests docs
    printf 'export function add(a, b) { return a + b; }\n' > lib/calc.js
    printf 'test("add", () => { expect(add(1,2)).toBe(3); });\n' > tests/calc.test.js
    pad="$(printf '%140s' '' | tr ' ' x)"
    i=0; while [ "$i" -lt 100 ]; do printf 'w\n' > "docs/a-long-document-name-that-fills-the-list-of-paths-$pad-$i.md"; i=$((i+1)); done
    git add -A; git commit -qm "LONG_LIST_SUBJECT many documents beside a tested change"
  ) >/dev/null 2>&1
}
JUDGE_LOG="$TMPROOT/judge-log-3901-long"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_long_list_push "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#3901 a push whose list of paths is over the bound is still judged, and passes"
shown "LONG_LIST_SUBJECT" "the subject is shown with the list over the bound"
note_absent "a list over the bound"
if [ -z "$OUT" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3901 a pass with the list over the bound should say nothing, got [$OUT]"; fi
case "$(ledger_last 14)" in
  "no note on the commit subjects (the list of the paths changed in the range this gate judges is longer than 20000 bytes)"*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: #3901 the record of a push judged with no note should say so, got [$(ledger_last 14)]" ;;
esac
held_rules "lib/calc.js=lib/calc.js has no test"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#3901 a push judged with no note is refused on the judge's word as before"
want_stderr "with no note on how to read them" "#3901 the refusal says the judge had no note"
want_stderr "longer than 20000 bytes" "#3901 the refusal says why the judge had no note"
want_stderr "and no list of the paths changed in the range this gate judges, because the list of the paths changed in the range this gate judges is longer than 20000 bytes\." "#3901 the refusal names the missing list for the range the gate judges"
if grep -Eiq "paths? (this|the) push changes" <<< "$ERR"; then fail=$((fail+1)); echo "FAIL: #3901 the refusal names the list as what the push changes. Got: [$ERR]"; else pass=$((pass+1)); fi

FAKE_GIT_3901="$TMPROOT/fake-git-3901"; mkdir -p "$FAKE_GIT_3901"
printf '#!/usr/bin/env bash\ncase " $* " in *" --name-status "*) exit 128 ;; esac\nexec "%s" "$@"\n' "$GIT_REAL" > "$FAKE_GIT_3901/git"; chmod +x "$FAKE_GIT_3901/git"
held_rules "NOTHING_MATCHES=none"
JUDGE_LOG="$TMPROOT/judge-log-3901-unread"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; seed_source_and_test "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push" "$FAKE_GIT_3901:$PATH_STUB"
note_absent "a list git failed to give"
want_allowed_notice "a pass with no note for a failed listing says so" "TEST GATE judged this push with no note on how to read its commit subjects \(git failed listing the paths"
held_rules "lib/calc.js=lib/calc.js has no test"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push" "$FAKE_GIT_3901:$PATH_STUB"
want_code 2 "#3901 a failed listing never lets an untested change through"
want_stderr "because git failed listing the paths" "#3901 the refusal says the listing failed"
JUDGE_LOG="$TMPROOT/judge-log-3901-unread-control"; mkdir -p "$JUDGE_LOG"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
note_shown "(control) the same push with git whole"

HOOK_NOW="$HOOK"; HOOK="$OLD_LIB_HOOKS/${HOOK##*/}"
held_rules "NOTHING_MATCHES=none"
JUDGE_LOG="$TMPROOT/judge-log-3901-oldlib"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; seed_source_and_test "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
note_absent "a library older than the gate"
want_allowed_notice "a pass beside a library with no note says so" "TEST GATE judged this push with no note on how to read its commit subjects \(lib/push-changes.sh beside this gate is older than the gate"
held_rules "lib/calc.js=lib/calc.js has no test"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#3901 beside a library with no note an untested change is still refused"
want_stderr "is older than the gate and holds no note" "#3901 the refusal says the library has no note"
HOOK="$HOOK_NOW"

mk_modkit_repo() {
  local w; w="$(mk_repo)"
  (
    cd "$w" || exit 1
    mkdir -p payload/mods/mod-kit/hooks payload/mods/mod-kit/tests
    printf 'export const HOLD = 1\n' > payload/mods/mod-kit/hooks/hold.ts
    printf 'export const DELIVER = 1\n' > payload/mods/mod-kit/hooks/deliver.ts
    printf "import { HOLD } from '../hooks/hold.ts'\ntest('hold', () => expect(HOLD).toBe(1))\n" > payload/mods/mod-kit/tests/hold.test.ts
    git add payload
    git commit -qm "mod-kit"
    git push -q
  ) >/dev/null 2>&1
  printf '%s' "$w"
}
put_copy() {
  (
    cd "$1" || exit 1
    mkdir -p payload/mods/newmod/hooks/mod-kit
    printf '%b' "$3" > "payload/mods/newmod/hooks/mod-kit/$2"
    if [ -n "${4:-}" ]; then git add "payload/mods/newmod/hooks/mod-kit/$2"; git commit -qm "$4"; fi
  ) >/dev/null 2>&1
}
call_has() {
  if [ -f "$1" ] && grep -qF -- "$2" "$1"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2258 $3: the judge was not shown $2"; fi
}
call_lacks() {
  if [ -f "$1/call.1" ] && ! grep -qF -- "$2" "$1"/call.* 2>/dev/null; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2258 $3: a reading was shown $2 (or the judge was never called)"; fi
}
if ( fail=0; call_lacks "$LATER_ONLY" "ONLY_A_LATER_READING_HOLDS_THIS" "a check of the check" >/dev/null; [ "$fail" = 1 ] ); then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #5703 (control) call_lacks passes text that a later reading was shown, so a counted copy shown in a later part of the code goes unseen"; fi
COPY=payload/mods/newmod/hooks/mod-kit

JUDGE_LOG="$TMPROOT/judge-log-2258a"; mkdir -p "$JUDGE_LOG"
W="$(mk_modkit_repo)"; put_copy "$W" hold.ts 'export const HOLD = 1\n' "new mod"
if git -C "$W" cat-file -e "HEAD:$COPY/hold.ts" 2>/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2258 the fixture committed no copy"; fi
STUB_CLAUDE_LOG="$JUDGE_LOG" HK_ID=t-2258a run_hook "$W" "git push"
want_code 0 "#2258 a new mod whose mod-kit copy is byte identical goes through"
want_row t-2258a nosource "#2258 the identical copy is recorded" "$COPY/hold.ts"
if [ "$(calls_in "$JUDGE_LOG")" = 0 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2258 a push of identical copies alone called the judge"; fi

W="$(mk_modkit_repo)"; put_copy "$W" hold.ts 'export const HOLD = 2\n' "new mod"
run_hook "$W" "git push"
want_code 2 "#2258 a copy differing by one byte is still refused"
want_stderr "$COPY/hold.ts" "#2258 the refusal names the differing copy"

W="$(mk_modkit_repo)"; put_copy "$W" deliver.ts 'export const DELIVER = 1\n' "new mod"
run_hook "$W" "git push"
want_code 2 "#2258 an identical copy of a helper no mod-kit test imports is still refused"

W="$(mk_modkit_repo)"; put_copy "$W" hold.ts 'export const HOLD = 1\n'
( cd "$W" && git rm -q payload/mods/mod-kit/tests/hold.test.ts && git add "$COPY/hold.ts" && git commit -qm "copy, drop test" ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "#2258 an identical copy is refused when the push removes mod-kit's test of it"

W="$(mk_modkit_repo)"; put_copy "$W" hold.ts 'export const HOLD = 1\n'
( cd "$W" && chmod +x "$COPY/hold.ts" && git add "$COPY/hold.ts" && git commit -qm "new mod" ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "#2258 an identical copy under a different mode is still refused"

W="$(mk_modkit_repo)"
( cd "$W" && printf 'export const BARE = 1\n' > payload/mods/mod-kit/hooks/bare.ts \
  && printf 'import { BARE } from "../hooks/bare"\n' > payload/mods/mod-kit/tests/bare.test.ts \
  && git add payload/mods/mod-kit && git commit -qm "bare helper" && git push -q ) >/dev/null 2>&1
put_copy "$W" bare.ts 'export const BARE = 1\n' "new mod"
run_hook "$W" "git push"
want_code 0 "#2258 an identical copy of a helper imported without its extension goes through"

W="$(mk_modkit_repo)"
( cd "$W" && ln -s hold.ts payload/mods/mod-kit/hooks/alias.ts \
  && printf "import { HOLD } from '../hooks/alias.ts'\n" > payload/mods/mod-kit/tests/alias.test.ts \
  && git add payload/mods/mod-kit && git commit -qm "alias" && git push -q \
  && mkdir -p "$COPY" && ln -s hold.ts "$COPY/alias.ts" && git add "$COPY/alias.ts" && git commit -qm "new mod" ) >/dev/null 2>&1
if [ "$(git -C "$W" ls-tree HEAD -- "$COPY/alias.ts" | cut -c1-6)" = 120000 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2258 the fixture committed no link copy"; fi
run_hook "$W" "git push"
want_code 2 "#2258 a copy of a symbolic link in mod-kit's hooks is still refused"

W="$(mk_modkit_repo)"
( cd "$W" && mkdir -p payload/mods/mod-kit/hooks/mod-kit && printf 'export const HOLD = 1\n' > payload/mods/mod-kit/hooks/mod-kit/hold.ts \
  && git add payload/mods/mod-kit/hooks/mod-kit/hold.ts && git commit -qm "self copy" ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "#2258 a file under mod-kit's own hooks/mod-kit is not counted as a copy"

W="$(mk_modkit_repo)"; put_copy "$W" hold.ts 'export const HOLD = 2\n' "wrong copy"
put_copy "$W" hold.ts 'export const HOLD = 1\n'
run_hook "$W" "git add $COPY/hold.ts && git commit -qm fix && git push"
want_code 0 "#2258 a copy the command's commit makes identical goes through"
W="$(mk_modkit_repo)"; put_copy "$W" hold.ts 'export const HOLD = 1\n' "right copy"
put_copy "$W" hold.ts 'export const HOLD = 3\n'
run_hook "$W" "git add $COPY/hold.ts && git commit -qm drift && git push"
want_code 2 "#2258 a copy the command's commit makes differ is refused"
want_stderr "$COPY/hold.ts" "#2258 the refusal names the copy the commit made differ"

. "$DIR/lib/test_index_hook.sh" || { fail=$((fail+1)); echo "FAIL: #3948 lib/test_index_hook.sh is missing"; }
W="$(mk_modkit_repo)"; put_copy "$W" hold.ts 'export const HOLD = 1\n' "right copy"
plant_index_hook "$W" >/dev/null 2>&1
put_copy "$W" hold.ts 'export const HOLD = 3\n'
if index_hook_hides "$W" "$COPY/hold.ts"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3948 the fixture's post-index-change hook did not hide the drift from a tree built by hand, so the row below measured nothing"; fi
run_hook "$W" "git add $COPY/hold.ts && git commit -qm drift && git push"
want_code 2 "#3948 a copy the command's commit makes differ is refused with a post-index-change hook in the checkout"
want_stderr "$COPY/hold.ts" "#3948 the refusal names the copy the hook would have hidden"
if [ "$(index_hook_runs "$W")" = 0 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3948 the checkout's post-index-change hook ran $(index_hook_runs "$W") time(s) on the copy of the index the gate builds its tree from"; fi

JUDGE_LOG="$TMPROOT/judge-log-2258b"; mkdir -p "$JUDGE_LOG"
W="$(mk_modkit_repo)"; put_copy "$W" hold.ts 'export const HOLD = 1\n'
( cd "$W" && mkdir -p payload/mods/newmod/tests \
  && printf 'export const OWN_MOD_MARKER = 1\n' > payload/mods/newmod/hooks/index.ts \
  && printf "import { OWN_MOD_MARKER } from '../hooks/index.ts'\n" > payload/mods/newmod/tests/index.test.ts \
  && git add payload/mods/newmod && git commit -qm "new mod with code" ) >/dev/null 2>&1
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#2258 a mod with its own tested code and an identical copy passes"
call_has "$JUDGE_LOG/call.1" "payload/mods/newmod/hooks/index.ts" "the mod's own code is judged"
call_lacks "$JUDGE_LOG" "$COPY/hold.ts" "the counted copy is left out of what the judge reads"
note_absent "a push holding a copy counted as tested"
case "$(ledger_last 14)" in
  "no note on the commit subjects (this push holds a copy the gate counted as tested and does not show the judge)"*) pass=$((pass+1)) ;;
  *) fail=$((fail+1)); echo "FAIL: #3901 the record of a push holding a counted copy should say why it had no note, got [$(ledger_last 14)]" ;;
esac
if [ -z "$OUT" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3901 a pass with a counted copy in the push should say nothing, got [$OUT]"; fi
JUDGE_LOG_COPY="$JUDGE_LOG"; JUDGE_LOG="$TMPROOT/judge-log-2258b-oldlib"; mkdir -p "$JUDGE_LOG"
HOOK_NOW="$HOOK"; HOOK="$OLD_LIB_HOOKS/${HOOK##*/}"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
HOOK="$HOOK_NOW"
if [ -s "$JUDGE_LOG/call.1" ] && cmp -s "$JUDGE_LOG/call.1" "$JUDGE_LOG_COPY/call.1"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3901 a push holding a counted copy should hand the judge the input it had before there was a note, byte for byte"; fi

FAKE_GIT_2337="$TMPROOT/fake-git-2337"; mkdir -p "$FAKE_GIT_2337"
cat > "$FAKE_GIT_2337/git" <<STUB
#!/usr/bin/env bash
fail=""; IFS= read -r fail < "$FAKE_GIT_2337/fail" 2>/dev/null
case "\$fail" in
  tree) [ "\${1:-}" = rev-parse ] && [[ "\$*" == *'^{tree}'* ]] && exit 128 ;;
  copy) [[ " \$* " == *" ls-tree "* ]] && [[ "\$*" == *newmod* ]] && exit 128 ;;
  src)  [[ " \$* " == *" ls-tree "* ]] && [[ "\$*" == *mod-kit/hooks/hold.ts* ]] && [[ "\$*" != *newmod* ]] && exit 128 ;;
  grep) [[ " \$* " == *" grep -l "* ]] && exit 128 ;;
  emptytree) [ "\${1:-}" = rev-parse ] && [[ "\$*" == *'^{tree}'* ]] && exit 0 ;;
esac
exec "$GIT_REAL" "\$@"
STUB
chmod +x "$FAKE_GIT_2337/git"
for mode in none tree copy src grep emptytree; do
  W="$(mk_modkit_repo)"; put_copy "$W" hold.ts 'export const HOLD = 1\n' "new mod"
  printf '%s\n' "$mode" > "$FAKE_GIT_2337/fail"
  run_hook "$W" "git push" "$FAKE_GIT_2337:$PATH_STUB"
  if [ "$mode" = none ]; then
    want_code 0 "#2337 control: the same stub with nothing failing still counts the identical copy"
  else
    want_code 2 "#2337 an identical copy counts as nothing when git fails at: $mode"
    want_stderr "$COPY/hold.ts" "#2337 the copy is judged as untested source when git fails at: $mode"
  fi
done

require_tests_suite_result
