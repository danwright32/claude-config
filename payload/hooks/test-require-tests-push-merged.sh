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

# --- claude-config#2028: a branch that merges a busy main is judged on its own change ----------------
# On 2026-11-01 four Pivot pull requests (#607, #644, #619, #621) each merged main into their branch
# and were refused, because the gate judged every change main had gained since the branch was last
# pushed: far past the 60,000 byte budget, and full of changes that passed the gate on their own
# branches. Now the push is judged against what merging main into the last pushed tip gives, so only
# the branch's own work is judged, and an edit made inside the merge itself (a conflict resolution,
# or anything else in neither parent) still is.
#
# The setup: lib/shared.js on main, a feature branch changing it with a test and pushed, then main
# gaining a large tested change (BIG_MAIN_MARKER, past the budget on its own) and merged in. $2:
#   own       the branch then adds lib/own.js with tests/own.test.js
#   untested  the branch then adds lib/own.js with no test
#   conflict  main also changed the line the branch changed; resolved to a value in neither parent
#   evil      a clean merge whose commit also adds lib/evil.js, in neither parent
# The stub refuses whatever shows it main's change, and passes anything else, so a pass means the
# judge was shown the branch's change without main's.
MERGE_RULES="$TMPROOT/judge-rules-2028"
printf 'BIG_MAIN_MARKER\t%s\n' '{"result":"{\"verdict\":\"block\",\"changes\":[],\"missing\":[\"main big change\"]}"}' > "$MERGE_RULES"
not_in_call() {   # <file> <text> <label>
  if [ -f "$1" ] && ! grep -q "$2" "$1"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2028 $3: the judge was shown $2 (or never called)"; fi
}
in_call() {   # <file> <text> <label>
  if [ -f "$1" ] && grep -q "$2" "$1"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2028 $3: the judge was not shown $2"; fi
}
in_a_call() {
  if grep -q "$2" "$1"/call.* 2>/dev/null; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2028 $3: no reading was shown $2"; fi
}
not_in_stderr() {   # <ERE> <label>
  if grep -Eq "$1" <<< "$ERR"; then fail=$((fail+1)); echo "FAIL: #2028 $2: stderr matched /$1/: [$ERR]"; else pass=$((pass+1)); fi
}

# The issue's push: the branch's own tested change, beside a merged main past the budget, passes.
JUDGE_LOG="$TMPROOT/judge-log-2028a"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_merged_main "$W" own
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$MERGE_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#2028 a branch that merged a large main and carries its own tested change passes"
in_call "$JUDGE_LOG/call.1" "lib/own.js" "the branch's own change is judged"
in_call "$JUDGE_LOG/call.1" "tests/own.test.js" "the branch's own test is shown"
not_in_call "$JUDGE_LOG/call.1" "BIG_MAIN_MARKER" "main's merged change is left out of the diff"
not_in_call "$JUDGE_LOG/call.1" "MAIN_COMMIT_SUBJECT" "main's commit subjects are left out of the messages"
if [ "$(calls_in "$JUDGE_LOG")" = 1 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2028 expected one judge call, got $(calls_in "$JUDGE_LOG")"; fi

# The same with its own change untested is refused, naming that change and not main's. The branch
# pushed tests/shared.test.js earlier, so since #2153 that test counts for the push and the judge,
# not the zero test floor, decides: the stub here refuses whatever shows it the named source file,
# as a judge finding the earlier test does not cover it would. The cases check the judge is shown
# the branch's earlier test and not main's change, and that the refusal names the branch's change.
merge_block_rules() {   # $1 = the source file the stub judge finds untested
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
not_in_call "$JUDGE_LOG/call.1" "BIG_MAIN_MARKER" "the untested push is judged without main's change"

# A conflict resolution is a change in the merge result in neither parent: it is still judged.
JUDGE_LOG="$TMPROOT/judge-log-2028c"; mkdir -p "$JUDGE_LOG"
merge_block_rules lib/shared.js
W="$(mk_repo)"; mk_merged_main "$W" conflict
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$MERGE_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#2028 an untested conflict resolution is refused"
want_stderr "lib/shared\.js" "#2028 the refusal names the resolved file"
not_in_stderr "lib/big\.js" "the conflict refusal does not name main's change"
not_in_call "$JUDGE_LOG/call.1" "BIG_MAIN_MARKER" "the conflict resolution is judged without main's change"

# So is an edit slipped into a clean merge's commit.
merge_block_rules lib/evil.js
W="$(mk_repo)"; mk_merged_main "$W" evil
STUB_CLAUDE_RULES="$MERGE_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#2028 an untested edit made inside a merge commit is refused"
want_stderr "lib/evil\.js" "#2028 the refusal names the edit made in the merge"
not_in_stderr "lib/big\.js" "the merge edit refusal does not name main's change"
# Restored for the cases below, which expect the stub to refuse only main's change.
printf 'BIG_MAIN_MARKER\t%s\n' '{"result":"{\"verdict\":\"block\",\"changes\":[],\"missing\":[\"main big change\"]}"}' > "$MERGE_RULES"

# No default branch known: the gate cannot tell main's commits from the branch's, so it judges
# everything, as before #2028, never nothing, and says main's changes could not be set apart.
JUDGE_LOG="$TMPROOT/judge-log-2028e"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_merged_main "$W" own
( cd "$W" && git remote set-head origin -d; git update-ref -d refs/remotes/origin/main; git update-ref -d refs/remotes/origin/master ) >/dev/null 2>&1
# The control: the upstream is still there, so this case reaches the merge question at all.
if git -C "$W" rev-parse --verify --quiet '@{u}' >/dev/null && ! git -C "$W" rev-parse --verify --quiet refs/remotes/origin/master >/dev/null && ! git -C "$W" rev-parse --verify --quiet refs/remotes/origin/main >/dev/null; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2028 the no default branch case lost its upstream or kept a default branch"; fi
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$MERGE_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#2028 with no default branch known, the whole push is judged"
in_a_call "$JUDGE_LOG" "BIG_MAIN_MARKER" "with no default branch known, main's change is judged too"
want_stderr "could not set apart" "#2028 the refusal says the merged changes could not be set apart"

# The merge cannot be worked out (git merge-tree fails): the same, everything is judged and said so.
FAKE_GIT_DIR="$TMPROOT/fake-git-2028"; mkdir -p "$FAKE_GIT_DIR"
printf '#!/usr/bin/env bash\n[ "${1:-}" = merge-tree ] && exit 128\nexec "%s" "$@"\n' "$GIT_REAL" > "$FAKE_GIT_DIR/git"; chmod +x "$FAKE_GIT_DIR/git"
JUDGE_LOG="$TMPROOT/judge-log-2028f"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; mk_merged_main "$W" own
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$MERGE_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push" "$FAKE_GIT_DIR:$PATH_STUB"
want_code 2 "#2028 when the merge cannot be worked out, the whole push is judged"
in_a_call "$JUDGE_LOG" "BIG_MAIN_MARKER" "when the merge cannot be worked out, main's change is judged too"
want_stderr "could not set apart" "#2028 the refusal says why main's changes were judged"

# --- claude-config#3901: the judge is told how to read a subject, and is still shown every one ----
# The rows above (#2028) are the controls for a plain merge of main: its changes leave the DIFF. A
# commit that reached main under ANOTHER id is in no diff either, but its subject is still listed,
# and the judge named a change from the subject alone. No subject is left out for that: whether main
# holds a commit can only be asked of the pusher's repository, where the shapes from "undone" down
# give a wrong answer about an own commit. The judge is shown a note under the subjects, with the
# list of every path the note rests on, and these rows hold that every subject, the note and the
# list reach it. The shapes, each on branch feature:
#   squash      cut from branch base, which main then took as ONE squash commit; base moved on
#               (merged main), so the upstream is no ancestor and the range starts on main
#   untested    the same, and the branch's last change has no test
#   borrowed    the same, and that last commit copies the subject of main's squash commit
#   empty       the same, with a commit that changes nothing between the base and the own work
#   shared      the same, and an own commit changes the file the base changed, as in the push refused
#   squashpart  first push, no upstream: main took the base at its first commit only
#   pick        a copy of one commit main has, made between two own commits, then main merged
#   partly      a commit of which main has only one of the two files
#   undone       an own untested file added, then removed, then a tested change; main merged
#   undonelast   the tested change first, then the file added and removed
#   undoneback   undone, and the merge commit of main puts the untested file back
#   undoneagain  undone, and a later own commit puts it back
#   redo         the pushed part removed a file main has; a side commit copying main's commit brings
#                it back
#   redoapart    the same with a newer main merged in the same push
#   driver       an own untested edit to a file main also edited, with a local merge driver named in
#                .git/info/attributes that hands git's merge main's side
#   driverdefault  the same driver set as merge.default
# Dates are pinned because git names the newer of two merge bases, and the squash shape rests on
# main's commit being that one; the control after the first case fails if it is not.
mk_held_by_main() {   # $1 = repo  $2 = kind
  local w="$1" kind="$2"
  (
    cd "$w" || exit 1
    main="$(git symbolic-ref --short HEAD)"
    git remote set-head origin "$main"
    at() { export GIT_AUTHOR_DATE="2030-01-01T00:0$1:00Z" GIT_COMMITTER_DATE="2030-01-01T00:0$1:00Z"; }
    put() {   # $1 = name  $2 = value  $3 = subject, or - to commit nothing  $4 = notest to leave the test out
      mkdir -p lib tests   # every time: a checkout of a branch with no file in them removes them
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
        # shared: both sides added the base's files, so the merge stops and the branch's side is kept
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
# The stub judge refuses when it is shown the text named: a source file named after it, as a judge
# finding that file untested would. It cannot follow the note, so no rule here names a subject.
held_push() {   # <kind> <log name> [setup run in the repo before the push]
  JUDGE_LOG="$TMPROOT/judge-log-3901-$2"; mkdir -p "$JUDGE_LOG"
  W="$(mk_repo)"; mk_held_by_main "$W" "$1"
  [ -z "${3:-}" ] || ( cd "$W" && eval "$3" ) >/dev/null 2>&1
  STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$HELD_RULES" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$W" "git push ${PUSH_ARGS:-}"
}

# The note is compared whole, with the heading of the list under it: its wording is the instruction,
# so a row that matched pieces of it would pass with a sentence turned round.

# The refused push: the base's two commits are under the branch, main holds them as one squash.
held_rules "NOTHING_MATCHES=none"
held_push squash a
# The control: the range starts on main, so the base's commits are in it, as in the push refused.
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

# With an untested change of its own it is refused, naming that change.
held_rules "lib/owntwo.js=lib/owntwo.js has no test"
held_push untested b
want_code 2 "#3901 the same branch with an untested change of its own is refused"
want_stderr "lib/owntwo\.js has no test" "#3901 the refusal names the branch's own change"
shown "OWN_TWO_SUBJECT" "the untested own change keeps its subject"
shown "BASE_ONE_SUBJECT" "the base's subject is still shown beside an untested own change"
note_shown "the note is shown on a push that is refused"

# The push refused on 2026-11-27 had its own work in the files the base changed, so those files are
# in the diff while the base's change to them is not.
held_rules "NOTHING_MATCHES=none"
held_push shared s
want_code 0 "#3901 own tested work in the file the base changed passes"
shown "BASE_ONE_SUBJECT" "the base's subject is shown when its file is in the diff"
shown "BASE_TWO_SUBJECT" "the base's last subject is shown when its file is in the diff"
shown "OWN_SHARED_SUBJECT" "the own commit in the shared file keeps its subject"
shown "export function more" "the own change in the shared file is judged"
unshown "^+export function base" "the base's change in the shared file is no added line"
note_shown "the note is shown where the base and the own work share a file"

# A base main took only in part, on a first push.
PUSH_ARGS="-u origin feature" held_push squashpart c
want_code 0 "#3901 a first push over a base main took in part passes on what main lacks"
shown "BASE_ONE_SUBJECT" "the base commit main holds is still shown on a first push"
shown "BASE_TWO_SUBJECT" "the base commit main lacks keeps its subject"
shown "lib/basetwo.js" "the base change main lacks is judged"

# One commit main has, copied under another id between two own commits.
held_push pick d
want_code 0 "#3901 a copy of a commit main has passes beside tested own commits"
shown "PICKED_COPY_SUBJECT" "the subject of the copy is still shown"
shown "OWN_TWO_SUBJECT" "the own commit beside the copy keeps its subject"
shown "OWN_THREE_SUBJECT" "the own commit after the merge keeps its subject"

# A commit of which main has only a part keeps its subject.
held_push partly e
shown "PARTLY_SUBJECT" "a commit main holds only in part keeps its subject"
shown "lib/halfb.js" "the part main lacks is judged"
# Nothing the pusher writes or moves drops a subject: main's subject copied onto an own commit,
held_push borrowed f
shown "MAIN_SQUASH_SUBJECT" "an own commit under main's subject keeps it"
shown "lib/owntwo.js" "and its change is judged"
# a local branch named for the default branch moved onto the push,
held_push squash g 'def="$(git symbolic-ref --short refs/remotes/origin/HEAD)"; git branch -f "${def#origin/}" HEAD'
shown "OWN_ONE_SUBJECT" "a local main moved onto the push drops no own subject"
shown "OWN_TWO_SUBJECT" "a local main moved onto the push drops no later own subject"
# and a commit that changes nothing, which is not a change main holds.
held_push empty h
shown "EMPTY_SUBJECT" "a commit that changes nothing keeps its subject"
shown "OWN_ONE_SUBJECT" "the own commit over it keeps its subject"
shown "BASE_ONE_SUBJECT" "the base under it is still shown"

# Where main cannot be read the note is still shown, under every subject.
held_push squash i 'git remote set-head origin -d; git update-ref -d refs/remotes/origin/main; git update-ref -d refs/remotes/origin/master'
shown "BASE_ONE_SUBJECT" "with no default branch known the base's subject stays"
note_shown "the note is shown with no default branch known"
held_push squash j 'git update-ref "$(git symbolic-ref refs/remotes/origin/HEAD)" refs/remotes/origin/HEAD~1'
shown "BASE_ONE_SUBJECT" "with a default branch ref behind the squash the base's subject stays"
shown "BASE_TWO_SUBJECT" "with a default branch ref behind the squash every base subject stays"
shown "lib/base.js" "and the base's change is judged as the branch's"

# Shapes where asking the pusher's repository whether main holds a commit answers wrongly about an
# own commit: each keeps every subject. An own commit undone inside the push:
PUSH_ARGS="-u origin feature" held_push undone l
want_code 0 "#3901 an own file added and removed again passes beside a tested change"
shown "UNDONE_ADD_SUBJECT" "an own commit undone inside the push keeps its subject"
shown "UNDONE_REMOVE_SUBJECT" "the own commit that undoes it keeps its subject"
shown "OWN_ONE_SUBJECT" "the tested own commit beside them keeps its subject"
unshown "lib/x.js" "the file added and removed is in no diff"
PUSH_ARGS="-u origin feature" held_push undonelast m
shown "UNDONE_ADD_SUBJECT" "an own commit undone last in the push keeps its subject"
shown "UNDONE_REMOVE_SUBJECT" "the removal of a file main never had keeps its subject"
# undone, and then put back by the merge commit or by a later commit, where the file is judged:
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
# A copy of a commit main has, where the pushed part of the branch had removed that commit's file:
held_rules "NOTHING_MATCHES=none"
held_push redo p
shown "REDO_SUBJECT" "a copy of main's commit whose file the diff shows keeps its subject"
shown "lib/y.js" "the file it brings back is in the diff"
held_push redoapart q
shown "REDO_SUBJECT" "the same copy keeps its subject when a newer main is merged too"
shown "lib/y.js" "the file it brings back is in the diff beside a merge of main"
# A merge driver in the pusher's own settings, which answered git's merge with main's side:
held_rules "lib/shared.js=lib/shared.js has no test"
PUSH_ARGS="-u origin feature" held_push driver r
want_code 2 "#3901 an untested own edit is refused with a local merge driver named for its file"
shown "OWN_EDIT_SUBJECT" "a local merge driver in the attributes drops no own subject"
PUSH_ARGS="-u origin feature" held_push driverdefault t
want_code 2 "#3901 an untested own edit is refused with a local default merge driver"
shown "OWN_EDIT_SUBJECT" "a local default merge driver drops no own subject"
note_shown "the note is shown whatever the local merge settings"

# The note rests on the list of every path, never on the code shown. A push whose code is cut at the
# size limit, with a script past the cut that no file list names, a removed file and a lock file:

require_tests_suite_result
