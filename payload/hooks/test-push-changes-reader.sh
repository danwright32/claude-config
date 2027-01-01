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
pass=0
fail=0
ok() { pass=$((pass+1)); }
no() { fail=$((fail+1)); echo "FAIL: $1"; }

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.pushreader.XXXXXXXX")" || TMPROOT=""
[ -n "$TMPROOT" ] && [ -d "$TMPROOT" ] || { echo "FAIL: could not make a scratch folder"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
trap 'rm -rf "$TMPROOT"' EXIT
export PUSH_GATE_LEDGER_DIR="$TMPROOT/ledger"

. "$DIR/lib/push-scope.sh"
. "$DIR/lib/push-changes.sh"
. "$DIR/lib/bent-git-fixture.sh"

bent_tally() { if [ "$2" = ok ]; then ok; else no "$1 ($2)"; fi; }
bent_caught() (
  cd "$1" || exit 4
  pc_resolve "git push" >/dev/null 2>&1 || exit 4
  case $'\n'"$PC_FILES"$'\n' in *$'\n'lib/a.py$'\n'*) ;; *) exit 5 ;; esac
  out="$(pc_diff . 2>/dev/null)" || exit 3
  case "$out" in *$'\n'"+BADLINE = 1"*) exit 0 ;; esac
  exit 1
)
bent_run_held() {
  BGF_SAID=""
  ( cd "$1" && pc_reading_open . && pc_resolve "git push" >/dev/null 2>&1
    pc_diff . >/dev/null 2>&1; rc=$?
    pc_diff lib/a.py >/dev/null 2>&1
    pc_reading_close
    exit "$rc" ) 2>/dev/null
  BGF_RC=$?
}
bent_run_own() {
  BGF_SAID=""
  ( cd "$1" && pc_resolve "git push" >/dev/null 2>&1
    pc_diff . >/dev/null 2>&1; rc=$?
    pc_diff lib/a.py >/dev/null 2>&1
    exit "$rc" ) 2>/dev/null
  BGF_RC=$?
}
BENT_PUSHED='def a():
    return 1
'
BENT_CLEAN='def a():
    return 1
CLEANLINE = 1
'
BENT_BAD='def a():
    return 1
BADLINE = 1
'
bgf_rows "$TMPROOT/bent" lib/a.py "$BENT_PUSHED" "$BENT_CLEAN" "$BENT_BAD" "BADLINE" bent_caught bent_tally
bgf_reading_rows "$TMPROOT/bent-held" lib/a.py "$BENT_PUSHED" "$BENT_CLEAN" "$BENT_BAD" bent_run_held bent_tally 3 diff
bgf_reading_rows "$TMPROOT/bent-own" lib/a.py "$BENT_PUSHED" "$BENT_CLEAN" "$BENT_BAD" bent_run_own bent_tally 3 diff

ODD="lib/caf$(printf '\303\251').txt"
S="$TMPROOT/ordinary/work"
mkdir -p "$TMPROOT/ordinary"
(
  git init -q --bare "$TMPROOT/ordinary/origin.git"
  git init -q -b main "$S"
  cd "$S" || exit 1
  git config user.email t@example.com; git config user.name tester; git config commit.gpgsign false
  mkdir -p lib
  printf 'one\ntwo\nthree\nfour\nfive\nsix\nseven\neight\nnine\nten\n' > lib/a.txt
  printf 'moved\nfile\nbody\n' > lib/old.txt
  git add lib/a.txt lib/old.txt && git commit -qm base
  git remote add origin "$TMPROOT/ordinary/origin.git" && git push -qu origin main
  printf 'one\ntwo\nthree\nfour\nFIVE\nsix\nseven\neight\nnine\nTEN\n' > lib/a.txt
  git mv lib/old.txt lib/new.txt
  printf 'x\n' > "$ODD"
  printf 'a\0b\n' > lib/blob.dat
  printf '<svg/>\n' > lib/logo.svg
  git add lib && git commit -qm change
) >/dev/null 2>&1
( cd "$S" && pc_resolve "git push" >/dev/null 2>&1
  printf '%s\n' "$PC_FILES" > "$TMPROOT/same-files"
  ps_git_read diff --name-only --diff-filter=ACMR "$PC_FROM" HEAD > "$TMPROOT/names-plain"
  pc_files_since "$PC_FROM" > "$TMPROOT/names-read"
  ps_git_read diff "${PC_DIFF_AS_WRITTEN[@]}" "$PC_FROM" HEAD -- . "${PC_EXCLUDES[@]}" > "$TMPROOT/patch-plain"
  pc_diff . > "$TMPROOT/patch-read"
  ps_git_read diff -U1 "${PC_DIFF_AS_WRITTEN[@]}" "$PC_FROM" HEAD -- lib/a.txt "${PC_EXCLUDES[@]}" > "$TMPROOT/narrow-plain"
  PC_DIFF_CONTEXT=1 pc_diff lib/a.txt > "$TMPROOT/narrow-read" ) 2>/dev/null
if grep -q '^lib/new.txt$' "$TMPROOT/same-files" && grep -qF "$ODD" "$TMPROOT/same-files" && [ "$(wc -l < "$TMPROOT/same-files" | tr -d ' ')" = 5 ]; then ok
else no "#3925 (control) an ordinary push of a changed, a moved, an oddly named, a binary and a left out file lists five files, got [$(tr '\n' ' ' < "$TMPROOT/same-files")]"; fi
for same in names patch narrow; do
  if [ -s "$TMPROOT/$same-plain" ] && cmp -s "$TMPROOT/$same-plain" "$TMPROOT/$same-read"; then ok
  else
    diff "$TMPROOT/$same-plain" "$TMPROOT/$same-read" > "$TMPROOT/$same-differ"
    no "#3925 an ordinary push: the $same the reader gives differ from what the pinned git in the checkout prints: $(head -n 8 "$TMPROOT/$same-differ")"
  fi
done
case "$(LC_ALL=C tr -d '\0' < "$TMPROOT/patch-read")" in
  *$'\n'"+++ b/$ODD"$'\n'*) ok ;;
  *) no "#3925 an ordinary push: a file whose name holds a letter outside ASCII is named as written in the patch" ;;
esac
case "$(LC_ALL=C tr '\0' '@' < "$TMPROOT/patch-read")" in
  *$'\n'"+a@b"$'\n'*) ok ;;
  *) no "#3925 an ordinary push: a file holding a null byte is still shown as text" ;;
esac

NOWHERE="$TMPROOT/no-such-folder"
( cd "$S" || exit 1
  TMPDIR="$NOWHERE" pc_reading_open . 2>/dev/null; printf 'open=%s said=%s\n' "$?" "${PC_SAID:-}"
  TMPDIR="$NOWHERE" pc_resolve "git push" >/dev/null 2>&1; printf 'resolve=%s why=%s\n' "$?" "${PC_LIST_WHY:-}"
  TMPDIR="$NOWHERE" pc_diff . >/dev/null 2>&1; printf 'diff=%s\n' "$?"
  printf 'range=%s\n' "$(pc_diff_unread 3 2>/dev/null)"
  printf 'pending=%s\n' "$(pc_diff_unread 4 2>/dev/null)"
  pc_reading_close ) > "$TMPROOT/unopened" 2>/dev/null
unopened="$(cat "$TMPROOT/unopened")"
case "$unopened" in *"open=3 said=no folder could be made in $NOWHERE"$'\n'*) ok ;; *) no "#3925 a reading a gate could not open keeps the reader's reason where the gate can say it, got [$unopened]" ;; esac
case "$unopened" in *$'\n'"resolve=3 why=no reading of the commits could be opened (no folder could be made in $NOWHERE), so git was never asked for the files the commits since "*) ok ;; *) no "#3925 a list not read for want of a reading says the reader's reason, never that git failed, got [$unopened]" ;; esac
case "$unopened" in *$'\n'"diff=3"$'\n'"range=no reading of the commits could be opened (no folder could be made in $NOWHERE), so git was never asked for the diff of the commits since "*) ok ;; *) no "#3925 a patch not read for want of a reading says the reader's reason, never that git failed, got [$unopened]" ;; esac
case "$unopened" in *$'\n'"pending=git failed reading the diff of the tracked files the commit in this command changes") ok ;; *) no "#3925 a read git itself failed in the checkout is still said as git failing, though no reading could be opened, got [$unopened]" ;; esac
opened="$( ( cd "$S" && pc_reading_open . 2>/dev/null; printf 'open=%s said=%s range=%s' "$?" "${PC_SAID-unset}" "$(pc_diff_unread 3 2>/dev/null)"; pc_reading_close ) 2>/dev/null )"
case "$opened" in "open=0 said= range=git failed reading the diff of the commits since "*) ok ;; *) no "#3925 with a reading open, a patch git failed is said as git failing, got [$opened]" ;; esac
for gate in require-tests-before-push.sh simplify-before-push.sh; do
  payload="$(HK_CWD="$S" python3 -c 'import json,os,sys; sys.stdout.write(json.dumps({"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":os.environ["HK_CWD"]}))')"
  notice="$(printf '%s' "$payload" | TMPDIR="$NOWHERE" bash "$DIR/$gate" 2>&1)"; rc=$?
  case "$rc>$notice" in
    "0>"*"no reading of the commits could be opened (no folder could be made in $NOWHERE), so git was never asked for"*) ok ;;
    *) no "#3925 $gate, with no place to make the reading's folder, says the reader's reason in its notice, got exit $rc and [${notice:0:500}]" ;;
  esac
  case "$notice" in *"git failed reading"*) no "#3925 $gate says git failed reading the commits when git was never asked: [${notice:0:500}]" ;; *) ok ;; esac
done

T="$TMPROOT/answered-head"
( mkdir -p "$T" && cd "$T" && git init -q . && printf 'one\n' > a.txt && git add a.txt \
  && git -c user.name=t -c user.email=t@example.com commit -qm one && git tag other \
  && printf 'two\n' > a.txt && git -c user.name=t -c user.email=t@example.com commit -qam two \
  && git replace HEAD other ) >/dev/null 2>&1
own_tree="$(cd "$T" && GIT_NO_REPLACE_OBJECTS=1 git rev-parse 'HEAD^{tree}' 2>/dev/null)"
answered_tree="$(cd "$T" && git rev-parse 'HEAD^{tree}' 2>/dev/null)"
if [ -n "$own_tree" ] && [ -n "$answered_tree" ] && [ "$own_tree" != "$answered_tree" ]; then ok
else no "#3925 (control) the checkout does not answer for HEAD with another commit's tree, so the three rows after this ask nothing"; fi
held_tree="$( cd "$T" && pc_reading_open . 2>/dev/null && { PC_COMMIT_IN_CHAIN=0 pc_push_tree; pc_reading_close; } )"
own_tree_row() { if [ "$2" = "$own_tree" ]; then ok; else no "#3925 $1 is the tree a replace ref in the checkout answers for HEAD with: got [$2], wanted [$own_tree]"; fi; }
own_tree_row "the tree a plain push delivers, asked with a reading held," "$( cd "$T" && pc_reading_open . 2>/dev/null && { PC_COMMIT_IN_CHAIN=0 pc_push_tree; pc_reading_close; } )"
own_tree_row "the tree a plain push delivers, asked with no reading held," "$( cd "$T" && PC_COMMIT_IN_CHAIN=0 pc_push_tree )"
own_tree_row "the tree of a commit the command makes first, in a checkout with no index file," "$( cd "$T" && rm -f .git/index && PC_COMMIT_IN_CHAIN=1 PC_PENDING_ALL="" pc_push_tree )"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
