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

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
