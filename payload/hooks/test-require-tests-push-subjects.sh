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

mk_cut_push() {   # $1 = repo  ->  a tested change of about 80 KB, then the script, the removal, the lock file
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
shown "CUT_LATE_SUBJECT" "the subject of the commit past the cut is shown"
note_shown "the note is shown on a push whose code is cut"
listed "zz/tool.sh" "a script past the cut, which no file list names"
listed "README.md (deleted)" "a file the push removes"
listed "yarn.lock (never shown: a generated, lock or image file)" "a file no gate shows"
listed "lib/aa.js" "the source file"
listed "tests/aa.test.js" "the test file"
unshown "and nothing else" "the note does not say the push changes nothing but what is shown"
# A judge that reads the list can refuse the script: its name reaches the judge beside the note.
held_rules "  - zz/tool.sh=zz/tool.sh has no test"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#3901 a judge that reads the list refuses an untested script past the cut"

# The note is shown on the other kinds of push too: one where a merge of main was set apart,
held_rules "NOTHING_MATCHES=none"
JUDGE_LOG="$TMPROOT/judge-log-3901-apart"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_merged_main "$W" own
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
unshown "BIG_MAIN_MARKER" "(control) the merge of main was set apart"
note_shown "the note is shown where a merge of main was set apart"
listed "lib/own.js" "the branch's own file beside a merge of main set apart"
# and one whose command commits before it pushes, where no commit holds the file yet.
JUDGE_LOG="$TMPROOT/judge-log-3901-first"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"
( cd "$W" && mkdir -p lib tests zz && printf 'export const p = 1;\n' > lib/pend.js \
    && printf 'test("p", () => { expect(p).toBe(1); });\n' > tests/pend.test.js && printf 'echo hi\n' > zz/pend.sh ) >/dev/null 2>&1
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" \
  run_hook "$W" "git add lib/pend.js tests/pend.test.js zz/pend.sh && git commit -m pend && git push"
# No commit holds the change yet, so no subject is listed and the note stands under an empty line.
if grep -qxF -- "${NOTE_3901%%$'\n'*}" "$JUDGE_LOG/call.1" 2>/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3901 the note is not shown, whole, where the command commits before it pushes"; fi
listed "zz/pend.sh" "a script the pending commit takes"
listed "lib/pend.js" "a source file the pending commit takes"

# A list longer than the bound is not shown in part: the judge gets no note and no list, reads the
# subjects as it did before there was a note, and the record and a refusal say so. A pass is silent,
# since a long list is no fault.
# Few files with names of about 200 bytes, never many files: the gate's work before the judge grows
# with the count of files, and under load a push of hundreds runs into the gate's own deadline.
mk_long_list_push() {   # $1 = repo  ->  a tested change beside 100 documents with names of 200 bytes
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
# The refusal names the list for the range the gate judges, as its heading would: a push that
# deletes another branch changes none of the listed paths.
want_stderr "and no list of the paths changed in the range this gate judges, because the list of the paths changed in the range this gate judges is longer than 20000 bytes\." "#3901 the refusal names the missing list for the range the gate judges"
if grep -Eiq "paths? (this|the) push changes" <<< "$ERR"; then fail=$((fail+1)); echo "FAIL: #3901 the refusal names the list as what the push changes. Got: [$ERR]"; else pass=$((pass+1)); fi

# A list git failed to give is no list: no note, the push judged as before, and a pass says so,
# since this one is a fault.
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
# The control: the same push with git whole carries the note.
JUDGE_LOG="$TMPROOT/judge-log-3901-unread-control"; mkdir -p "$JUDGE_LOG"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
note_shown "(control) the same push with git whole"

# The gate beside a library older than itself, which has no note: the push is judged as before, and
# the gate says the note was not there instead of judging in silence.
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

# The list says what the WHOLE push does to each path, the command's own commit included. An earlier
# commit of the push removes a file and the command adds a new file back at its path: the push ends
# --- claude-config#2258: a mod's byte identical copy of a mod-kit helper is tested by mod-kit ------
# Every mod keeps copies of mod-kit's helpers at payload/mods/<mod>/hooks/mod-kit/, and the gate
# refused a new mod for them alone (a new guard, 2026-11-04, for hold.ts and skew.ts). A copy
# whose bytes and mode match payload/mods/mod-kit/hooks/<same name> in the tree the push delivers,
# and which a test under payload/mods/mod-kit/tests/ in that tree imports, is counted as tested.
# Anything short of that is judged as before, and each narrowing is seen to refuse here.
mk_modkit_repo() {   # -> a repo whose remote holds mod-kit's hold.ts and its test, and deliver.ts untested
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
# put_copy <repo> <helper> <content> [commit message]: writes the new mod's copy, committed when a
# message is given.
put_copy() {
  (
    cd "$1" || exit 1
    mkdir -p payload/mods/newmod/hooks/mod-kit
    printf '%b' "$3" > "payload/mods/newmod/hooks/mod-kit/$2"
    if [ -n "${4:-}" ]; then git add "payload/mods/newmod/hooks/mod-kit/$2"; git commit -qm "$4"; fi
  ) >/dev/null 2>&1
}
call_has() {   # <file> <text> <label>
  if [ -f "$1" ] && grep -qF -- "$2" "$1"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2258 $3: the judge was not shown $2"; fi
}
call_lacks() {   # <file> <text> <label>
  if [ -f "$1" ] && ! grep -qF -- "$2" "$1"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2258 $3: the judge was shown $2 (or never called)"; fi
}
COPY=payload/mods/newmod/hooks/mod-kit

# The issue's push: a new mod carrying only an identical copy goes through, with no judge called,
# and the record names the copy it counted.
JUDGE_LOG="$TMPROOT/judge-log-2258a"; mkdir -p "$JUDGE_LOG"
W="$(mk_modkit_repo)"; put_copy "$W" hold.ts 'export const HOLD = 1\n' "new mod"
# The control: the copy really is in the commit, so the allow below is not an empty push.
if git -C "$W" cat-file -e "HEAD:$COPY/hold.ts" 2>/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2258 the fixture committed no copy"; fi
STUB_CLAUDE_LOG="$JUDGE_LOG" HK_ID=t-2258a run_hook "$W" "git push"
want_code 0 "#2258 a new mod whose mod-kit copy is byte identical goes through"
want_row t-2258a nosource "#2258 the identical copy is recorded" "$COPY/hold.ts"
if [ "$(calls_in "$JUDGE_LOG")" = 0 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2258 a push of identical copies alone called the judge"; fi

# One byte different: refused as untested, naming the copy, exactly as before.
W="$(mk_modkit_repo)"; put_copy "$W" hold.ts 'export const HOLD = 2\n' "new mod"
run_hook "$W" "git push"
want_code 2 "#2258 a copy differing by one byte is still refused"
want_stderr "$COPY/hold.ts" "#2258 the refusal names the differing copy"

# Identical, but no mod-kit test imports that helper: refused.
W="$(mk_modkit_repo)"; put_copy "$W" deliver.ts 'export const DELIVER = 1\n' "new mod"
run_hook "$W" "git push"
want_code 2 "#2258 an identical copy of a helper no mod-kit test imports is still refused"

# Identical, but the same push deletes mod-kit's test: the tree the push delivers has none, so refused.
W="$(mk_modkit_repo)"; put_copy "$W" hold.ts 'export const HOLD = 1\n'
( cd "$W" && git rm -q payload/mods/mod-kit/tests/hold.test.ts && git add "$COPY/hold.ts" && git commit -qm "copy, drop test" ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "#2258 an identical copy is refused when the push removes mod-kit's test of it"

# Identical bytes under another mode (made executable): refused, since it is not the same file.
W="$(mk_modkit_repo)"; put_copy "$W" hold.ts 'export const HOLD = 1\n'
( cd "$W" && chmod +x "$COPY/hold.ts" && git add "$COPY/hold.ts" && git commit -qm "new mod" ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "#2258 an identical copy under a different mode is still refused"

# A mod-kit test importing the helper without its extension, in double quotes, counts the same.
W="$(mk_modkit_repo)"
( cd "$W" && printf 'export const BARE = 1\n' > payload/mods/mod-kit/hooks/bare.ts \
  && printf 'import { BARE } from "../hooks/bare"\n' > payload/mods/mod-kit/tests/bare.test.ts \
  && git add payload/mods/mod-kit && git commit -qm "bare helper" && git push -q ) >/dev/null 2>&1
put_copy "$W" bare.ts 'export const BARE = 1\n' "new mod"
run_hook "$W" "git push"
want_code 0 "#2258 an identical copy of a helper imported without its extension goes through"

# A symbolic link in mod-kit's hooks is not a helper file, even when the copy is the same link.
W="$(mk_modkit_repo)"
( cd "$W" && ln -s hold.ts payload/mods/mod-kit/hooks/alias.ts \
  && printf "import { HOLD } from '../hooks/alias.ts'\n" > payload/mods/mod-kit/tests/alias.test.ts \
  && git add payload/mods/mod-kit && git commit -qm "alias" && git push -q \
  && mkdir -p "$COPY" && ln -s hold.ts "$COPY/alias.ts" && git add "$COPY/alias.ts" && git commit -qm "new mod" ) >/dev/null 2>&1
if [ "$(git -C "$W" ls-tree HEAD -- "$COPY/alias.ts" | cut -c1-6)" = 120000 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2258 the fixture committed no link copy"; fi
run_hook "$W" "git push"
want_code 2 "#2258 a copy of a symbolic link in mod-kit's hooks is still refused"

# mod-kit's own hooks/mod-kit folder is not a copy of anything.
W="$(mk_modkit_repo)"
( cd "$W" && mkdir -p payload/mods/mod-kit/hooks/mod-kit && printf 'export const HOLD = 1\n' > payload/mods/mod-kit/hooks/mod-kit/hold.ts \
  && git add payload/mods/mod-kit/hooks/mod-kit/hold.ts && git commit -qm "self copy" ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "#2258 a file under mod-kit's own hooks/mod-kit is not counted as a copy"

# Compared in the tree the push DELIVERS: the committed copy differs, and the command's own commit
# makes it identical, so it goes through; and the other way round it is refused.
W="$(mk_modkit_repo)"; put_copy "$W" hold.ts 'export const HOLD = 2\n' "wrong copy"
put_copy "$W" hold.ts 'export const HOLD = 1\n'
run_hook "$W" "git add $COPY/hold.ts && git commit -qm fix && git push"
want_code 0 "#2258 a copy the command's commit makes identical goes through"
W="$(mk_modkit_repo)"; put_copy "$W" hold.ts 'export const HOLD = 1\n' "right copy"
put_copy "$W" hold.ts 'export const HOLD = 3\n'
run_hook "$W" "git add $COPY/hold.ts && git commit -qm drift && git push"
want_code 2 "#2258 a copy the command's commit makes differ is refused"
want_stderr "$COPY/hold.ts" "#2258 the refusal names the copy the commit made differ"

# The same drift with a post-index-change hook in the checkout (claude-config#3948). Git runs that
# hook each time it writes an index there, the copy the delivered tree is built from included, and
# this one puts the index as it stood before the drift in the copy's place. The tree then showed
# the copy still identical, and the push went through as carrying no source. The control builds a
# tree by hand with nothing keeping hooks out and must see the hook hide the drift, or the row
# measured nothing.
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

# Beside the mod's own code and test: the judge is still called, on the mod's own change, and is
# never shown the counted copy among the source files or in the diff.
JUDGE_LOG="$TMPROOT/judge-log-2258b"; mkdir -p "$JUDGE_LOG"
W="$(mk_modkit_repo)"; put_copy "$W" hold.ts 'export const HOLD = 1\n'
( cd "$W" && mkdir -p payload/mods/newmod/tests \
  && printf 'export const OWN_MOD_MARKER = 1\n' > payload/mods/newmod/hooks/index.ts \
  && printf "import { OWN_MOD_MARKER } from '../hooks/index.ts'\n" > payload/mods/newmod/tests/index.test.ts \
  && git add payload/mods/newmod && git commit -qm "new mod with code" ) >/dev/null 2>&1
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#2258 a mod with its own tested code and an identical copy passes"
call_has "$JUDGE_LOG/call.1" "payload/mods/newmod/hooks/index.ts" "the mod's own code is judged"
call_lacks "$JUDGE_LOG/call.1" "$COPY/hold.ts" "the counted copy is left out of what the judge reads"
# claude-config#3901: a list of every path would name the copy, and a list without it would not be
# every path. So this push gets no list and no note: the judge reads what it read before there was a
# note, byte for byte (the same gate beside a library with no note is handed the same input), and
# the record says why.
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

# claude-config#2337: when the gate cannot read the tree or git fails part way, an otherwise
# identical, tested copy counts as nothing and is judged as untested source (refused, as before
# #2258). A stub git on the path fails one call at a time: STUB_GIT_FAIL names which. The control
# case runs the same stub with nothing to fail and must still let the copy through, so each refusal
# below is the failure's doing and not the stub's.
FAKE_GIT_2337="$TMPROOT/fake-git-2337"; mkdir -p "$FAKE_GIT_2337"
cat > "$FAKE_GIT_2337/git" <<STUB
#!/usr/bin/env bash
case "\${STUB_GIT_FAIL:-}" in
  tree) [ "\${1:-}" = rev-parse ] && [[ "\$*" == *'HEAD^{tree}'* ]] && exit 128 ;;
  copy) [ "\${1:-}" = ls-tree ] && [[ "\$*" == *newmod* ]] && exit 128 ;;
  src)  [ "\${1:-}" = ls-tree ] && [[ "\$*" == *mod-kit/hooks/hold.ts* ]] && [[ "\$*" != *newmod* ]] && exit 128 ;;
  grep) [ "\${1:-}" = grep ] && exit 128 ;;
  emptytree) [ "\${1:-}" = rev-parse ] && [[ "\$*" == *'HEAD^{tree}'* ]] && exit 0 ;;
esac
exec "$GIT_REAL" "\$@"
STUB
chmod +x "$FAKE_GIT_2337/git"
for mode in none tree copy src grep emptytree; do
  W="$(mk_modkit_repo)"; put_copy "$W" hold.ts 'export const HOLD = 1\n' "new mod"
  STUB_GIT_FAIL="$mode" run_hook "$W" "git push" "$FAKE_GIT_2337:$PATH_STUB"
  if [ "$mode" = none ]; then
    want_code 0 "#2337 control: the same stub with nothing failing still counts the identical copy"
  else
    want_code 2 "#2337 an identical copy counts as nothing when git fails at: $mode"
    want_stderr "$COPY/hold.ts" "#2337 the copy is judged as untested source when git fails at: $mode"
  fi
done

require_tests_suite_result
