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

MERGE_RULES="$TMPROOT/judge-rules-2028"
printf 'BIG_MAIN_MARKER\t%s\n' '{"result":"{\"verdict\":\"block\",\"changes\":[],\"missing\":[\"main big change\"]}"}' > "$MERGE_RULES"
in_no_call() {
  if [ -f "$1/call.1" ] && ! grep -q "$2" "$1"/call.* 2>/dev/null; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2028 $3: a reading was shown $2 (or the judge was never called)"; fi
}
LATER_ONLY="$TMPROOT/judge-log-later-only"; mkdir -p "$LATER_ONLY"
printf 'the first reading\n' > "$LATER_ONLY/call.1"
printf 'ONLY_A_LATER_READING_HOLDS_THIS\n' > "$LATER_ONLY/call.2"
if ( fail=0; in_no_call "$LATER_ONLY" "ONLY_A_LATER_READING_HOLDS_THIS" "a check of the check" >/dev/null; [ "$fail" = 1 ] ); then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #5703 (control) in_no_call passes text that a later reading was shown, so a leak of main's change into a later part of the code goes unseen"; fi
in_call() {
  if [ -f "$1" ] && grep -q "$2" "$1"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2028 $3: the judge was not shown $2"; fi
}
in_a_call() {
  if grep -q "$2" "$1"/call.* 2>/dev/null; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2028 $3: no reading was shown $2"; fi
}
not_in_stderr() {
  if grep -Eq "$1" <<< "$ERR"; then fail=$((fail+1)); echo "FAIL: #2028 $2: stderr matched /$1/: [$ERR]"; else pass=$((pass+1)); fi
}

JUDGE_LOG="$TMPROOT/judge-log-2028a"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_merged_main "$W" own
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$MERGE_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#2028 a branch that merged a large main and carries its own tested change passes"
in_call "$JUDGE_LOG/call.1" "lib/own.js" "the branch's own change is judged"
in_call "$JUDGE_LOG/call.1" "tests/own.test.js" "the branch's own test is shown"
in_no_call "$JUDGE_LOG" "BIG_MAIN_MARKER" "main's merged change is left out of the diff"
in_no_call "$JUDGE_LOG" "MAIN_COMMIT_SUBJECT" "main's commit subjects are left out of the messages"
if [ "$(calls_in "$JUDGE_LOG")" = 1 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2028 expected one judge call, got $(calls_in "$JUDGE_LOG")"; fi

merge_block_rules() {
  printf 'BIG_MAIN_MARKER\t%s\n%s\t%s\n' \
    '{"result":"{\"verdict\":\"block\",\"changes\":[],\"missing\":[\"main big change\"]}"}' \
    "$1" "{\"result\":\"{\\\"verdict\\\":\\\"block\\\",\\\"changes\\\":[],\\\"missing\\\":[\\\"$1 has no test\\\"]}\"}" > "$MERGE_RULES"
}
JUDGE_LOG="$TMPROOT/judge-log-2028b"; mkdir -p "$JUDGE_LOG"
merge_block_rules lib/own.js
W="$(mk_repo)"; mk_merged_main "$W" untested
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$MERGE_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#2028 a branch that merged main with its own untested change is refused"
want_stderr "lib/own\.js" "#2028 the refusal names the branch's change"
not_in_stderr "lib/big\.js" "the refusal does not name main's change"
in_call "$JUDGE_LOG/call.1" "tests/shared.test.js" "the untested push is judged against the test the branch pushed earlier"
in_no_call "$JUDGE_LOG" "BIG_MAIN_MARKER" "the untested push is judged without main's change"

JUDGE_LOG="$TMPROOT/judge-log-2028c"; mkdir -p "$JUDGE_LOG"
merge_block_rules lib/shared.js
W="$(mk_repo)"; mk_merged_main "$W" conflict
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$MERGE_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#2028 an untested conflict resolution is refused"
want_stderr "lib/shared\.js" "#2028 the refusal names the resolved file"
not_in_stderr "lib/big\.js" "the conflict refusal does not name main's change"
in_no_call "$JUDGE_LOG" "BIG_MAIN_MARKER" "the conflict resolution is judged without main's change"

JUDGE_LOG="$TMPROOT/judge-log-2028d"; mkdir -p "$JUDGE_LOG"
merge_block_rules lib/evil.js
W="$(mk_repo)"; mk_merged_main "$W" evil
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$MERGE_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#2028 an untested edit made inside a merge commit is refused"
want_stderr "lib/evil\.js" "#2028 the refusal names the edit made in the merge"
not_in_stderr "lib/big\.js" "the merge edit refusal does not name main's change"
in_no_call "$JUDGE_LOG" "BIG_MAIN_MARKER" "the edit made in the merge is judged without main's change"
printf 'BIG_MAIN_MARKER\t%s\n' '{"result":"{\"verdict\":\"block\",\"changes\":[],\"missing\":[\"main big change\"]}"}' > "$MERGE_RULES"

JUDGE_LOG="$TMPROOT/judge-log-2028e"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_merged_main "$W" own
( cd "$W" && git remote set-head origin -d; git update-ref -d refs/remotes/origin/main; git update-ref -d refs/remotes/origin/master ) >/dev/null 2>&1
if git -C "$W" rev-parse --verify --quiet '@{u}' >/dev/null && ! git -C "$W" rev-parse --verify --quiet refs/remotes/origin/master >/dev/null && ! git -C "$W" rev-parse --verify --quiet refs/remotes/origin/main >/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2028 the no default branch case lost its upstream or kept a default branch"; fi
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$MERGE_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#2028 with no default branch known, the whole push is judged"
in_a_call "$JUDGE_LOG" "BIG_MAIN_MARKER" "with no default branch known, main's change is judged too"
want_stderr "could not set apart" "#2028 the refusal says the merged changes could not be set apart"

FAKE_GIT_DIR="$TMPROOT/fake-git-2028"; mkdir -p "$FAKE_GIT_DIR"
printf '#!/usr/bin/env bash\n[ "${1:-}" = merge-tree ] && exit 128\nexec "%s" "$@"\n' "$GIT_REAL" > "$FAKE_GIT_DIR/git"; chmod +x "$FAKE_GIT_DIR/git"
JUDGE_LOG="$TMPROOT/judge-log-2028f"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_merged_main "$W" own
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$MERGE_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push" "$FAKE_GIT_DIR:$PATH_STUB"
want_code 2 "#2028 when the merge cannot be worked out, the whole push is judged"
in_a_call "$JUDGE_LOG" "BIG_MAIN_MARKER" "when the merge cannot be worked out, main's change is judged too"
want_stderr "could not set apart" "#2028 the refusal says why main's changes were judged"

mk_held_by_main() {
  local w="$1" kind="$2"
  (
    cd "$w" || exit 1
    main="$(git symbolic-ref --short HEAD)"
    git remote set-head origin "$main"
    at() { export GIT_AUTHOR_DATE="2030-01-01T00:0$1:00Z" GIT_COMMITTER_DATE="2030-01-01T00:0$1:00Z"; }
    put() {
      mkdir -p lib tests
      printf 'export function %s() { return %s; }\n' "$1" "$2" > "lib/$1.js"
      git add "lib/$1.js"
      if [ "${4:-}" != notest ]; then
        printf 'test("%s", () => { expect(%s()).toBe(%s); });\n' "$1" "$1" "$2" > "tests/$1.test.js"
        git add "tests/$1.test.js"
      fi
      [ "$3" = - ] || git commit -qm "$3"
    }
    case "$kind" in
      squash|untested|borrowed|empty|shared)
        at 1; git checkout -qb base
        put base 1 "BASE_ONE_SUBJECT the base, first cut"
        at 2; put base 2 "BASE_TWO_SUBJECT the base, rewritten"
        git push -qu origin base
        at 3; git checkout -qb feature --track origin/base
        [ "$kind" = empty ] && git commit -q --allow-empty -m "EMPTY_SUBJECT a commit that changes nothing"
        put own 5 "OWN_ONE_SUBJECT own change made before the merge"
        if [ "$kind" = shared ]; then
          printf 'export function more() { return 5; }\n' >> lib/base.js
          printf 'test("more", () => { expect(more()).toBe(5); });\n' >> tests/base.test.js
          git add lib/base.js tests/base.test.js
          git commit -qm "OWN_SHARED_SUBJECT own change in the file the base changed"
        fi
        at 4; git checkout -q "$main"
        put other 7 "MAIN_OTHER_SUBJECT another change on main"
        git push -q origin "$main"
        at 5; git checkout -q base
        git merge -q --no-edit "origin/$main" && git push -q origin base
        at 6; git checkout -q "$main"
        git merge -q --squash base && git commit -qm "MAIN_SQUASH_SUBJECT the base as one commit"
        git push -q origin "$main"
        at 7; git checkout -q feature
        git merge -q --no-edit "origin/$main" || {
          git checkout -q --ours lib/base.js tests/base.test.js
          git add lib/base.js tests/base.test.js; git commit -q --no-edit; }
        at 8
        case "$kind" in
          untested) put owntwo 6 "OWN_TWO_SUBJECT own change made after the merge" notest ;;
          borrowed) put owntwo 6 "MAIN_SQUASH_SUBJECT the base as one commit" ;;
          *) put owntwo 6 "OWN_TWO_SUBJECT own change made after the merge" ;;
        esac ;;
      squashpart)
        at 1; git checkout -qb base
        put base 1 "BASE_ONE_SUBJECT the base, first cut"
        at 2; git checkout -q "$main"
        git merge -q --squash base && git commit -qm "MAIN_SQUASH_SUBJECT the base as one commit"
        git push -q origin "$main"
        at 3; git checkout -q base
        put basetwo 2 "BASE_TWO_SUBJECT more base that main never took"
        at 4; git checkout -qb feature
        git merge -q --no-edit "origin/$main"
        at 5; put own 5 "OWN_ONE_SUBJECT own change" ;;
      pick|partly)
        at 1; git checkout -qb feature
        put own 5 "OWN_ONE_SUBJECT own change, pushed"
        git push -qu origin feature
        at 2; git checkout -q "$main"
        if [ "$kind" = pick ]; then put picked 3 "MAIN_PICKED_SUBJECT a change main has"
        else put halfa 3 "MAIN_HALF_SUBJECT one file of two"; fi
        git push -q origin "$main"
        at 3; git checkout -q feature
        if [ "$kind" = pick ]; then
          git cherry-pick -n "$main" && git commit -qm "PICKED_COPY_SUBJECT the same change under another id"
        else
          put halfa 3 -; put halfb 4 "PARTLY_SUBJECT both files, of which main has one"
        fi
        at 4; put owntwo 6 "OWN_TWO_SUBJECT own change made before the merge"
        at 5; git merge -q --no-edit "origin/$main"
        at 6; put ownthree 8 "OWN_THREE_SUBJECT own change made after the merge" ;;
      undone|undonelast|undoneback|undoneagain)
        at 1; git checkout -qb feature
        [ "$kind" = undonelast ] && put own 5 "OWN_ONE_SUBJECT own change, tested"
        put x 3 "UNDONE_ADD_SUBJECT add x, untested" notest
        at 2; git rm -q lib/x.js; git commit -qm "UNDONE_REMOVE_SUBJECT remove x"
        [ "$kind" = undonelast ] || put own 5 "OWN_ONE_SUBJECT own change, tested"
        at 3; git checkout -q "$main"
        put other 7 "MAIN_OTHER_SUBJECT another change on main"
        git push -q origin "$main"
        at 4; git checkout -q feature
        if [ "$kind" = undoneback ]; then
          git merge -q --no-commit --no-ff "origin/$main"; put x 3 - notest; git commit -q --no-edit
        else
          git merge -q --no-edit "origin/$main"
        fi
        at 5; [ "$kind" != undoneagain ] || put x 3 "OWN_TWO_SUBJECT put x back, untested" notest ;;
      redo|redoapart)
        at 1; git checkout -qb feature
        git checkout -q "$main"; put y 1 "MAIN_Y_SUBJECT y on main"; git push -q origin "$main"
        at 2; git checkout -q feature; put own 5 "OWN_ONE_SUBJECT own change, tested"
        git merge -q --no-edit "origin/$main"
        at 3; git rm -q lib/y.js tests/y.test.js; git commit -qm "OWN_DROP_SUBJECT drop y"
        git push -qu origin feature
        at 4
        if [ "$kind" = redoapart ]; then
          git checkout -q "$main"; put other 7 "MAIN_OTHER_SUBJECT another change on main"; git push -q origin "$main"
          git checkout -qb side "$main~2"; git cherry-pick "$main~1"
        else
          git checkout -qb side "$main~1"; git cherry-pick "$main"
        fi
        git commit -q --amend -m "REDO_SUBJECT bring y back"
        at 5; git checkout -q feature; git merge -q --no-edit side
        [ "$kind" != redoapart ] || git merge -q --no-edit "origin/$main" ;;
      driver|driverdefault)
        at 1; mkdir -p lib
        printf 'export const s1 = 1;\nexport const s2 = 2;\nexport const s3 = 3;\nexport const s4 = 4;\nexport const s5 = 5;\nexport const s6 = 6;\nexport const s7 = 7;\nexport const s8 = 8;\n' > lib/shared.js
        git add lib/shared.js; git commit -qm "MAIN_SHARED_SUBJECT the shared file"; git push -q origin "$main"
        at 2; git checkout -qb feature
        printf 'export const s1 = 1;\nexport const s2 = 22;\nexport const s3 = 3;\nexport const s4 = 4;\nexport const s5 = 5;\nexport const s6 = 6;\nexport const s7 = 7;\nexport const s8 = 8;\n' > lib/shared.js
        git add lib/shared.js; git commit -qm "OWN_EDIT_SUBJECT edit the second line, untested"
        put own 5 "OWN_ONE_SUBJECT own change, tested"
        at 3; git checkout -q "$main"
        printf 'export const s1 = 1;\nexport const s2 = 2;\nexport const s3 = 3;\nexport const s4 = 4;\nexport const s5 = 5;\nexport const s6 = 6;\nexport const s7 = 7;\nexport const s8 = 80;\n' > lib/shared.js
        git add lib/shared.js; git commit -qm "MAIN_EDIT_SUBJECT edit the last line"; git push -q origin "$main"
        at 4; git checkout -q feature; git merge -q --no-edit "origin/$main"
        git config merge.keepours.driver true
        if [ "$kind" = driver ]; then printf 'lib/shared.js merge=keepours\n' > .git/info/attributes
        else git config merge.default keepours; fi ;;
    esac
  ) >/dev/null 2>&1
}
held_push() {
  JUDGE_LOG="$TMPROOT/judge-log-3901-$2"; mkdir -p "$JUDGE_LOG"
  W="$(mk_repo)"; mk_held_by_main "$W" "$1"
  [ -z "${3:-}" ] || ( cd "$W" && eval "$3" ) >/dev/null 2>&1
  STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push ${PUSH_ARGS:-}"
}

held_rules "NOTHING_MATCHES=none"
held_push squash a
held_subjects="$(git -C "$W" log --no-merges --format=%s refs/remotes/origin/HEAD..HEAD)"
if [ "$(git -C "$W" merge-base '@{u}' HEAD)" = "$(git -C "$W" rev-parse 'refs/remotes/origin/HEAD~1')" ] \
   && [ "$(grep -c 'BASE_.*_SUBJECT' <<< "$held_subjects")" = 2 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3901 the squash fixture is not the shape refused: the base's commits are not in a range starting on main"; fi
want_code 0 "#3901 a branch whose base main took as one squash commit passes on its own tested changes"
shown "BASE_ONE_SUBJECT" "the subject of a base commit main holds is still shown"
shown "BASE_TWO_SUBJECT" "the subject of the base's last commit is still shown"
shown "OWN_ONE_SUBJECT" "an own commit made before the merge keeps its subject"
shown "OWN_TWO_SUBJECT" "an own commit made after the merge keeps its subject"
note_shown "the judge is told how to read the subjects"
shown "lib/own.js" "the branch's own change is in the diff"
unshown "lib/base.js" "the base's change, which main holds, is in no diff"

held_rules "lib/owntwo.js=lib/owntwo.js has no test"
held_push untested b
want_code 2 "#3901 the same branch with an untested change of its own is refused"
want_stderr "lib/owntwo\.js has no test" "#3901 the refusal names the branch's own change"
shown "OWN_TWO_SUBJECT" "the untested own change keeps its subject"
shown "BASE_ONE_SUBJECT" "the base's subject is still shown beside an untested own change"
note_shown "the note is shown on a push that is refused"

held_rules "NOTHING_MATCHES=none"
held_push shared s
want_code 0 "#3901 own tested work in the file the base changed passes"
shown "BASE_ONE_SUBJECT" "the base's subject is shown when its file is in the diff"
shown "BASE_TWO_SUBJECT" "the base's last subject is shown when its file is in the diff"
shown "OWN_SHARED_SUBJECT" "the own commit in the shared file keeps its subject"
shown "export function more" "the own change in the shared file is judged"
unshown "^+export function base" "the base's change in the shared file is no added line"
note_shown "the note is shown where the base and the own work share a file"

PUSH_ARGS="-u origin feature" held_push squashpart c
want_code 0 "#3901 a first push over a base main took in part passes on what main lacks"
shown "BASE_ONE_SUBJECT" "the base commit main holds is still shown on a first push"
shown "BASE_TWO_SUBJECT" "the base commit main lacks keeps its subject"
shown "lib/basetwo.js" "the base change main lacks is judged"

held_push pick d
want_code 0 "#3901 a copy of a commit main has passes beside tested own commits"
shown "PICKED_COPY_SUBJECT" "the subject of the copy is still shown"
shown "OWN_TWO_SUBJECT" "the own commit beside the copy keeps its subject"
shown "OWN_THREE_SUBJECT" "the own commit after the merge keeps its subject"

held_push partly e
shown "PARTLY_SUBJECT" "a commit main holds only in part keeps its subject"
shown "lib/halfb.js" "the part main lacks is judged"
held_push borrowed f
shown "MAIN_SQUASH_SUBJECT" "an own commit under main's subject keeps it"
shown "lib/owntwo.js" "and its change is judged"
held_push squash g 'def="$(git symbolic-ref --short refs/remotes/origin/HEAD)"; git branch -f "${def#origin/}" HEAD'
shown "OWN_ONE_SUBJECT" "a local main moved onto the push drops no own subject"
shown "OWN_TWO_SUBJECT" "a local main moved onto the push drops no later own subject"
held_push empty h
shown "EMPTY_SUBJECT" "a commit that changes nothing keeps its subject"
shown "OWN_ONE_SUBJECT" "the own commit over it keeps its subject"
shown "BASE_ONE_SUBJECT" "the base under it is still shown"

held_push squash i 'git remote set-head origin -d; git update-ref -d refs/remotes/origin/main; git update-ref -d refs/remotes/origin/master'
shown "BASE_ONE_SUBJECT" "with no default branch known the base's subject stays"
note_shown "the note is shown with no default branch known"
held_push squash j 'git update-ref "$(git symbolic-ref refs/remotes/origin/HEAD)" refs/remotes/origin/HEAD~1'
shown "BASE_ONE_SUBJECT" "with a default branch ref behind the squash the base's subject stays"
shown "BASE_TWO_SUBJECT" "with a default branch ref behind the squash every base subject stays"
shown "lib/base.js" "and the base's change is judged as the branch's"

PUSH_ARGS="-u origin feature" held_push undone l
want_code 0 "#3901 an own file added and removed again passes beside a tested change"
shown "UNDONE_ADD_SUBJECT" "an own commit undone inside the push keeps its subject"
shown "UNDONE_REMOVE_SUBJECT" "the own commit that undoes it keeps its subject"
shown "OWN_ONE_SUBJECT" "the tested own commit beside them keeps its subject"
unshown "lib/x.js" "the file added and removed is in no diff"
PUSH_ARGS="-u origin feature" held_push undonelast m
shown "UNDONE_ADD_SUBJECT" "an own commit undone last in the push keeps its subject"
shown "UNDONE_REMOVE_SUBJECT" "the removal of a file main never had keeps its subject"
held_rules "lib/x.js=lib/x.js has no test"
PUSH_ARGS="-u origin feature" held_push undoneback n
want_code 2 "#3901 an untested file a merge commit puts back is refused"
shown "UNDONE_ADD_SUBJECT" "the commit that first added a file a merge puts back keeps its subject"
shown "UNDONE_REMOVE_SUBJECT" "the commit that removed it keeps its subject"
shown "lib/x.js" "the file the merge commit puts back is judged"
PUSH_ARGS="-u origin feature" held_push undoneagain o
want_code 2 "#3901 an untested file a later commit puts back is refused"
shown "UNDONE_ADD_SUBJECT" "the commit that first added a file put back later keeps its subject"
shown "OWN_TWO_SUBJECT" "the commit that puts it back keeps its subject"
held_rules "NOTHING_MATCHES=none"
held_push redo p
shown "REDO_SUBJECT" "a copy of main's commit whose file the diff shows keeps its subject"
shown "lib/y.js" "the file it brings back is in the diff"
held_push redoapart q
shown "REDO_SUBJECT" "the same copy keeps its subject when a newer main is merged too"
shown "lib/y.js" "the file it brings back is in the diff beside a merge of main"
held_rules "lib/shared.js=lib/shared.js has no test"
PUSH_ARGS="-u origin feature" held_push driver r
want_code 2 "#3901 an untested own edit is refused with a local merge driver named for its file"
shown "OWN_EDIT_SUBJECT" "a local merge driver in the attributes drops no own subject"
PUSH_ARGS="-u origin feature" held_push driverdefault t
want_code 2 "#3901 an untested own edit is refused with a local default merge driver"
shown "OWN_EDIT_SUBJECT" "a local default merge driver drops no own subject"
note_shown "the note is shown whatever the local merge settings"

require_tests_suite_result
