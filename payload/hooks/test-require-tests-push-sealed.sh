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
. "$DIR/lib/test_sealed_page.sh" || {
  echo "FAIL: $(basename "$0"): lib/test_sealed_page.sh is missing, so there is no sealed page to push. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

PAGE=docs/design/settled/picker.html
NEVER="(never shown: a generated, lock or image file)"
SEALED="$TMPROOT/sealed.html"; seal_page "SEALED_PAGE_TEXT" 2000 > "$SEALED"
SMALL="$TMPROOT/small.html"; seal_page "SEALED_PAGE_TEXT" > "$SMALL"
EDITED="$TMPROOT/edited.html"; sed 's/SEALED_PAGE_TEXT/SEALED_PAGE_TEXT, by hand/' "$SEALED" > "$EDITED"
UNSEALED="$TMPROOT/unsealed.html"; sed '$d' "$SEALED" > "$UNSEALED"
FITS="$TMPROOT/fits.html"; seal_page "SEALED_PAGE_TEXT" 1500 > "$FITS"
OTHER="$TMPROOT/other.html"; seal_page "OTHER_PAGE_TEXT" 2000 > "$OTHER"
FITS_BYTES="$(wc -c < "$FITS" | tr -d ' ')"
if [ "$(wc -c < "$SEALED" | tr -d ' ')" -gt 60000 ] && [ "$(wc -c < "$SMALL" | tr -d ' ')" -lt 5000 ] && [ "$FITS_BYTES" -gt 46000 ] && [ "$FITS_BYTES" -lt 55000 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #5679 the fixtures are not one page over what a reading holds, one well under it and one that only just fits"; fi

push_page() {
  W="$(mk_repo)"; seed_source_and_test "$W"
  ( cd "$W" && mkdir -p "$(dirname "$2")" && cp "$1" "$2" && git add -A && git commit -qm "settle the picker" ) >/dev/null 2>&1
  judged "$W" "git push" "${3:-}"
}
judged() {
  JUDGE_LOG="$(mktemp -d "$TMPROOT/judge.XXXXXX")"
  STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="${3:-}" STUB_CLAUDE_OUT="$PASS_JSON" run_hook "$1" "$2"
}
read_by_judge() {
  if grep -q "SEALED_PAGE_TEXT" "$JUDGE_LOG"/call.* 2>/dev/null; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #5679 $1 was not shown to any reading"; fi
}
recorded() {
  case "$(ledger_last 14)" in *"$1"*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #5679 $2: the record reads [$(ledger_last 14)]" ;; esac
}

push_page "$SEALED" "$PAGE"
want_code 0 "#5679 a tested change beside a sealed design page over the limit passes"
unshown "SEALED_PAGE_TEXT" "#5679 the sealed page is left out of every reading"
shown "lib/calc.js" "#5679 and the code beside it is still read"
listed "$PAGE $NEVER" "#5679 the reviewer is told the page changed and is not shown"
recorded "left out as a settled design page whose seal is intact: $PAGE" "#5679 a pass names the page left out"
if [ "$(calls_in "$JUDGE_LOG")" = 1 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #5679 a small change beside a sealed page took $(calls_in "$JUDGE_LOG") readings, wanted 1"; fi

held_rules "lib/calc.js=lib/calc.js has no test"
push_page "$SEALED" "$PAGE" "$HELD_RULES"
want_code 2 "#5679 an untested change beside a sealed page is still refused"
want_stderr "its seal is intact" "#5679 the refusal says why a page was not read"
want_stderr "  - $PAGE" "#5679 the refusal names the page"

push_page "$SEALED" docs/design/older/round.HTML
unshown "SEALED_PAGE_TEXT" "#5679 a sealed page in another folder under docs/design, of any case, is left out"

push_page "$SMALL" "$PAGE"
read_by_judge "a sealed page on a push that fits one reading"

push_page "$FITS" "$PAGE"
read_by_judge "a sealed page most of a reading long, on a push that still fits one reading"

W="$(mk_repo)"
( cd "$W" && mkdir -p docs/design/settled && cp "$SEALED" "$PAGE" && git add -A && git commit -qm "settle the picker" && git push -q ) >/dev/null 2>&1
seed_source_and_test "$W"
( cd "$W" && git mv "$PAGE" docs/design/settled/moved.html && cp "$OTHER" docs/design/settled/other.html && git add -A && git commit -qm "move the picker" ) >/dev/null 2>&1
judged "$W" "git push"
want_code 0 "#5679 a moved sealed page beside a new one passes"
unshown "SEALED_PAGE_TEXT" "#5679 a moved sealed page is not shown as the whole page deleted"
shown "rename to docs/design/settled/moved.html" "#5679 a moved sealed page is shown as a move"
unshown "OTHER_PAGE_TEXT" "#5679 the new sealed page beside a moved one is still left out"

push_page "$EDITED" "$PAGE"
read_by_judge "a page edited by hand after its seal"
push_page "$UNSEALED" "$PAGE"
read_by_judge "a page with no seal"
push_page "$SEALED" src/page.html
read_by_judge "a sealed page outside docs/design"
push_page "$SEALED" "docs/design/pick[er].html"
read_by_judge "a sealed page whose name would match other files"

W="$(mk_repo)"; seed_source_and_test "$W"
( cd "$W" && mkdir -p docs/design/settled && cp "$EDITED" "$PAGE" && cp "$SEALED" docs/design/settled/other.html && sed -i.bak 's/SEALED_PAGE_TEXT/OTHER_PAGE_TEXT/' "$PAGE" && rm -f "$PAGE.bak" && git add -A && git commit -qm "two pages" ) >/dev/null 2>&1
judged "$W" "git push"
unshown "SEALED_PAGE_TEXT" "#5679 a sealed page beside one edited by hand is left out"
if grep -q "OTHER_PAGE_TEXT" "$JUDGE_LOG"/call.* 2>/dev/null; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #5679 a page edited by hand was not read beside a sealed one"; fi

W="$(mk_repo)"; seed_source_and_test "$W"
( cd "$W" && mkdir -p docs/design/settled && cp "$SEALED" "$PAGE" ) >/dev/null 2>&1
judged "$W" "git add $PAGE && git commit -qm settle && git push"
want_code 0 "#5679 a sealed page the command itself commits passes"
unshown "SEALED_PAGE_TEXT" "#5679 a sealed page the command itself commits is left out"
W="$(mk_repo)"; seed_source_and_test "$W"
( cd "$W" && mkdir -p docs/design/settled && cp "$SEALED" "$PAGE" && git add "$PAGE" && git commit -qm "settle" && cp "$EDITED" "$PAGE" ) >/dev/null 2>&1
judged "$W" "git add $PAGE && git commit -qm edit && git push"
read_by_judge "a sealed page the command's own commit edits by hand"

W="$(mk_repo)"; seed_source_and_test "$W"
( cd "$W" && mkdir -p docs/design/settled && cp "$EDITED" "$PAGE" && git add -A && git commit -qm "edit the picker by hand" \
  && git replace "$(git rev-parse "HEAD:$PAGE")" "$(git hash-object -w "$SEALED")" ) >/dev/null 2>&1
if [ "$(cd "$W" && git cat-file blob "HEAD:$PAGE" 2>/dev/null | cksum)" = "$(cksum < "$SEALED")" ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3925 (control) the checkout does not answer for the page edited by hand with the sealed one, so the row after this asks nothing"; fi
judged "$W" "git push"
read_by_judge "(#3925) a page edited by hand, where a replace ref in the checkout answers for it with the sealed page,"

W="$(mk_repo)"; seed_source_and_test "$W"
( cd "$W" && mkdir -p docs/design/settled && cp "$SEALED" "$PAGE" && git add -A && git commit -qm "settle the picker" \
  && git tag sealed-head && git reset -q --soft HEAD^ && cp "$EDITED" "$PAGE" && git add -A && git commit -qm "edit the picker by hand" \
  && git replace HEAD sealed-head ) >/dev/null 2>&1
if [ "$(cd "$W" && git rev-parse 'HEAD^{tree}' 2>/dev/null)" = "$(cd "$W" && git rev-parse 'sealed-head^{tree}' 2>/dev/null)" ] \
    && [ "$(cd "$W" && GIT_NO_REPLACE_OBJECTS=1 git cat-file blob "HEAD:$PAGE" 2>/dev/null | cksum)" = "$(cksum < "$EDITED")" ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3925 (control) the checkout does not answer for the commit that edits the page by hand with the commit that holds the sealed one, so the row after this asks nothing"; fi
judged "$W" "git push"
read_by_judge "(#3925) a page edited by hand in a commit a replace ref in the checkout answers for with the commit that holds the sealed page,"

HOOK_NOW="$HOOK"
NO_CHECKER="$TMPROOT/no-checker/hooks"; mkdir -p "$NO_CHECKER"
cp "$HOOK" "$NO_CHECKER/"; cp -RL "$DIR/lib" "$NO_CHECKER/lib"
HOOK="$NO_CHECKER/${HOOK_NOW##*/}"
push_page "$SEALED" "$PAGE"
read_by_judge "a sealed page where the design rounds skill's check is missing"
NO_READER="$TMPROOT/no-reader/hooks"; mkdir -p "$NO_READER" "$TMPROOT/no-reader/skills"
cp "$HOOK_NOW" "$NO_READER/"; cp -RL "$DIR/lib" "$NO_READER/lib"; cp -RL "$DIR/../skills/design-rounds" "$TMPROOT/no-reader/skills/design-rounds"
HOOK="$NO_READER/${HOOK_NOW##*/}"
push_page "$SEALED" "$PAGE"
unshown "SEALED_PAGE_TEXT" "#5679 (control) a copy of the gate with the check beside it leaves the page out"
rm -f "$NO_READER/lib/sealed-design-pages.sh"
push_page "$SEALED" "$PAGE"
read_by_judge "a sealed page where the shared reader of seals is missing"
HOOK="$HOOK_NOW"

require_tests_suite_result
