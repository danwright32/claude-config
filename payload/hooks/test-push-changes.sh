#!/usr/bin/env bash
# Tests for lib/push-changes.sh: what a push carries, the one judge call, and the record of what
# each model judged push gate did (claude-config#1075, #1076). The gates' own suites drive it end to
# end through the real hooks; this one pins each function's contract, the failure paths of the judge
# call above all, since both gates run on every push in every project and fail open on each.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/test_bad_byte_locale.sh" || {
  echo "FAIL: $(basename "$0"): lib/test_bad_byte_locale.sh is missing, so its cases with a byte that is not UTF-8 have no locale to run under."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
BAD_BYTE_LOCALE="$(bad_byte_locale)"
LIB="$DIR/lib/push-changes.sh"

pass=0
fail=0
ok() { pass=$((pass+1)); }
no() { fail=$((fail+1)); echo "FAIL: $1"; }

TMPROOT="$(mktemp -d)"
trap 'rm -rf "$TMPROOT"' EXIT
export PUSH_GATE_LEDGER_DIR="$TMPROOT/ledger"
PATH_BASE="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"

# shellcheck source=lib/push-scope.sh
. "$DIR/lib/push-scope.sh"
# shellcheck source=lib/push-changes.sh
. "$LIB"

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

# ---- pc_resolve / pc_diff -------------------------------------------------------------------------
W="$(mk_repo)"
( cd "$W" && mkdir -p lib tests docs \
    && printf 'def committed_marker():\n    return 1\n' > lib/a.py \
    && printf '{"lockfileVersion": 3}\n' > package-lock.json \
    && printf '<svg/>\n' > lib/logo.svg \
    && git add lib/a.py package-lock.json lib/logo.svg && git commit -qm "add a" \
    && printf 'def pending_marker():\n    return 2\n' > lib/b.py \
    && printf 'def test_b():\n    assert True\n' > tests/test_b.py \
    && printf 'stray_marker = 1\n' > lib/stray.py ) >/dev/null 2>&1

# From a subdirectory, with a commit pending: the answer is the same as from the root. The add names
# its paths as a person in that directory would, relative to it.
( cd "$W/docs" && pc_resolve "git add ../lib/b.py ../tests/test_b.py && git commit -m b && git push"
  rc=$?
  [ "$rc" -eq 0 ] || { echo "rc $rc"; exit 1; }
  [ "$PWD" = "$(cd "$W" && pwd -P)" ] || [ "$PWD" = "$W" ] || { echo "left the shell in $PWD, not the root"; exit 1; }
  printf '%s\n' "$PC_FILES" > "$TMPROOT/files"
  pc_diff . > "$TMPROOT/diff-all"
  pc_diff tests/test_b.py > "$TMPROOT/diff-test"
  pc_diff . ':(exclude)tests/test_b.py' > "$TMPROOT/diff-code"
  pc_messages > "$TMPROOT/msgs"
  printf '%s %s\n' "$PC_COMMIT_IN_CHAIN" "$PC_WIDENED" > "$TMPROOT/flags"
) > "$TMPROOT/resolve-out" 2>&1 || no "pc_resolve from a subdirectory: $(cat "$TMPROOT/resolve-out")"
for f in lib/a.py lib/b.py tests/test_b.py; do
  if grep -qx "$f" "$TMPROOT/files"; then ok; else no "PC_FILES is missing $f: [$(tr '\n' ' ' < "$TMPROOT/files")]"; fi
done
if grep -qx lib/stray.py "$TMPROOT/files"; then no "PC_FILES holds an untracked file the add did not name"; else ok; fi
if grep -q committed_marker "$TMPROOT/diff-all" && grep -q pending_marker "$TMPROOT/diff-all" && grep -q test_b "$TMPROOT/diff-all"; then ok; else no "the whole diff lacks the committed, the pending or the new test file"; fi
if grep -q stray_marker "$TMPROOT/diff-all"; then no "the diff shows an untracked file the commit does not take"; else ok; fi
if grep -q lockfileVersion "$TMPROOT/diff-all" || grep -q '<svg' "$TMPROOT/diff-all"; then no "the shared excludes did not keep a lock file or an image out"; else ok; fi
if grep -q '^+def test_b' "$TMPROOT/diff-test" && ! grep -q pending_marker "$TMPROOT/diff-test"; then ok; else no "a pathspec of one new file did not give exactly its diff, as added lines"; fi
if grep -q test_b "$TMPROOT/diff-code"; then no "an exclude pathspec did not keep the test out of the rest of the diff"; else ok; fi
if grep -qx -- '- add a' "$TMPROOT/msgs"; then ok; else no "pc_messages did not list the commit the push carries: [$(cat "$TMPROOT/msgs")]"; fi
if [ "$(cat "$TMPROOT/flags")" = "1 0" ]; then ok; else no "commit in chain and widened flags: [$(cat "$TMPROOT/flags")]"; fi

# PC_FILES names only files the push DELIVERS, never one it deletes: a gate reading each named file
# from the pushed tree (the suite deadline check in scanners-before-push.sh, #2330) would otherwise
# fail to read a deleted one and refuse a push that only removes it (#2341 review). Asked of a
# deletion already committed, one staged with git rm, and one a git add -A in the command takes.
W="$(mk_repo)"
( cd "$W" && mkdir -p tests \
    && printf 'one\n' > tests/test-gone-committed.sh && printf 'two\n' > tests/test-gone-staged.sh \
    && printf 'three\n' > tests/test-gone-added.sh && printf 'four\n' > tests/test-kept.sh \
    && git add tests && git commit -qm suites && git push -q \
    && git rm -q tests/test-gone-committed.sh && git commit -qm "drop one" \
    && git rm -q tests/test-gone-staged.sh && rm -f tests/test-gone-added.sh \
    && printf 'five\n' >> tests/test-kept.sh ) >/dev/null 2>&1
( cd "$W" && pc_resolve "git add -A && git commit -m drop && git push"
  printf '%s\n' "$PC_FILES" > "$TMPROOT/del-files"
) > "$TMPROOT/del-out" 2>&1 || no "pc_resolve over deletions: $(cat "$TMPROOT/del-out")"
for f in tests/test-gone-committed.sh tests/test-gone-staged.sh tests/test-gone-added.sh; do
  if grep -qx "$f" "$TMPROOT/del-files"; then no "PC_FILES names $f, which the push deletes: [$(tr '\n' ' ' < "$TMPROOT/del-files")]"; else ok; fi
done
if grep -qx tests/test-kept.sh "$TMPROOT/del-files"; then ok; else no "PC_FILES lost the changed tests/test-kept.sh beside the deletions: [$(tr '\n' ' ' < "$TMPROOT/del-files")]"; fi

# ---- names git prints in quotes (claude-config#3955) ----------------------------------------------
# git prints a name holding a double quote, a backslash or a character outside ASCII in quotes with
# escapes. A line like that ends in a quote and names no file, so it is never source and matches no
# pathspec; read null separated, the name is the one on disk. A name holding a control byte, or one
# that is not UTF-8, cannot be carried in a line list or handed to the text tools the gates use, so
# it stays in quotes with those bytes escaped, on one line.
QN_CAFE="$(printf 'lib/caf\303\251.py')"
QN_TAB="$(printf 'lib/a\tb.py')"
qn_is() {   # $1 = file holding what was read  $2 = the lines wanted, in any order  $3 = label
  if [ "$(LC_ALL=C sort "$1" 2>/dev/null)" = "$(printf '%s\n' "$2" | LC_ALL=C sort)" ]; then ok
  else no "#3955 $3, got [$(tr '\n' '|' < "$1" 2>/dev/null)]"; fi
}
printf 'lib/plain.py\0lib/we"ird.py\0%s\0lib/back\\slash.py\0%s\0lib/a\nb.py\0lib/esc\033.py\0lib/bad\351.py\0' "$QN_CAFE" "$QN_TAB" \
  | ps_names_from_z > "$TMPROOT/qn-names" 2>/dev/null
qn_is "$TMPROOT/qn-names" "$(printf 'lib/plain.py\nlib/we"ird.py\n%s\nlib/back\\slash.py\n"lib/a\\tb.py"\n"lib/a\\nb.py"\n"lib/esc\\033.py"\n"lib/bad\\351.py"' "$QN_CAFE")" \
  "ps_names_from_z should give each name as it is on disk, and in quotes on one line a name with a control byte or a byte that is not UTF-8"

# A plain push: PC_FILES holds the names on disk, a pathspec built from one shows its change, and
# the list of paths a judge is given is still built, in the form git prints.
W="$(mk_repo)"
( cd "$W" && mkdir -p lib \
    && printf 'def quoted_marker():\n    return 1\n' > 'lib/we"ird.py' \
    && printf 'def cafe_marker():\n    return 2\n' > "$QN_CAFE" \
    && printf 'def slash_marker():\n    return 3\n' > 'lib/back\slash.py' \
    && printf 'def tab_marker():\n    return 4\n' > "$QN_TAB" \
    && printf 'def plain_marker():\n    return 5\n' > lib/plain.py \
    && git add lib && git commit -qm "odd names" ) >/dev/null 2>&1
( cd "$W" && pc_resolve "git push"; echo "$?" > "$TMPROOT/qn-rc"
  printf '%s\n' "$PC_FILES" > "$TMPROOT/qn-files"
  pc_diff 'lib/we"ird.py' "$QN_CAFE" 'lib/back\slash.py' > "$TMPROOT/qn-diff"
  pc_paths > "$TMPROOT/qn-paths"; echo "$?" > "$TMPROOT/qn-paths-rc" ) > "$TMPROOT/qn-out" 2>&1
[ "$(cat "$TMPROOT/qn-rc")" = 0 ] && ok || no "#3955 pc_resolve of a plain push of oddly named files: rc [$(cat "$TMPROOT/qn-rc")] $(cat "$TMPROOT/qn-out")"
qn_is "$TMPROOT/qn-files" "$(printf 'lib/plain.py\nlib/we"ird.py\n%s\nlib/back\\slash.py\n"lib/a\\tb.py"' "$QN_CAFE")" \
  "PC_FILES of a plain push should hold each name as it is on disk, and the name with a tab in quotes"
if grep -q quoted_marker "$TMPROOT/qn-diff" && grep -q cafe_marker "$TMPROOT/qn-diff" && grep -q slash_marker "$TMPROOT/qn-diff" \
   && ! grep -q plain_marker "$TMPROOT/qn-diff"; then ok
else no "#3955 pc_diff of three oddly named files should show exactly their changes, got [$(grep '^+def' "$TMPROOT/qn-diff" | tr '\n' ' ')]"; fi
if [ "$(cat "$TMPROOT/qn-paths-rc")" = 0 ] && [ "$(grep -c '' "$TMPROOT/qn-paths")" = 5 ] \
   && grep -qxF '  - "lib/we\"ird.py"' "$TMPROOT/qn-paths" && grep -qxF '  - lib/plain.py' "$TMPROOT/qn-paths"; then ok
else no "#3955 pc_paths of a plain push of oddly named files should list all five as git prints them, got rc [$(cat "$TMPROOT/qn-paths-rc")] [$(tr '\n' '|' < "$TMPROOT/qn-paths")]"; fi

# A command that commits first: a changed file and a new file with such names are both in PC_FILES,
# the new file's text is in the diff, and the tree the push delivers holds it.
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'def old():\n    return 0\n' > "$QN_CAFE" \
    && git add lib && git commit -qm base && git push -q \
    && printf 'def cafe_pending_marker():\n    return 2\n' > "$QN_CAFE" \
    && printf 'def quoted_pending_marker():\n    return 1\n' > 'lib/we"ird.py' ) >/dev/null 2>&1
QN_CHAIN="git add -A && git commit -m odd && git push"
( cd "$W" && ps_pending_files "$QN_CHAIN" > "$TMPROOT/qp-plain"
  ps_pending_files "$QN_CHAIN" real > "$TMPROOT/qp-real"
  pc_resolve "$QN_CHAIN"; echo "$?" > "$TMPROOT/qp-rc"
  printf '%s\n' "$PC_FILES" > "$TMPROOT/qp-files"
  pc_diff . > "$TMPROOT/qp-diff"
  tree="$(pc_push_tree)"
  git ls-tree -r --name-only -z "${tree:-none}" 2>/dev/null | tr '\0' '\n' > "$TMPROOT/qp-tree" ) > "$TMPROOT/qp-out" 2>&1
[ "$(cat "$TMPROOT/qp-rc")" = 0 ] && ok || no "#3955 pc_resolve of a commit that takes oddly named files: rc [$(cat "$TMPROOT/qp-rc")] $(cat "$TMPROOT/qp-out")"
qn_is "$TMPROOT/qp-files" "$(printf 'lib/we"ird.py\n%s' "$QN_CAFE")" "PC_FILES should hold the oddly named files the command's commit takes"
if grep -q cafe_pending_marker "$TMPROOT/qp-diff" && grep -q quoted_pending_marker "$TMPROOT/qp-diff"; then ok
else no "#3955 pc_diff should show the changed and the new oddly named file the command's commit takes, got [$(grep '^+def' "$TMPROOT/qp-diff" | tr '\n' ' ')]"; fi
if grep -qxF 'lib/we"ird.py' "$TMPROOT/qp-tree" && grep -qxF "$QN_CAFE" "$TMPROOT/qp-tree"; then ok
else no "#3955 the tree the push delivers should hold the oddly named files the command's commit takes, got [$(tr '\n' '|' < "$TMPROOT/qp-tree")]"; fi
# The pending reader gives the names on disk only to a caller that asks. Asked plainly, as the gates
# that read it directly do, it prints what git prints.
qn_is "$TMPROOT/qp-real" "$(printf 'EXACT\nlib/we"ird.py\n%s' "$QN_CAFE")" "ps_pending_files asked for real names should give them as they are on disk"
qn_is "$TMPROOT/qp-plain" 'EXACT
"lib/caf\303\251.py"
"lib/we\"ird.py"' "(control) ps_pending_files asked plainly should print the names as git prints them"

# A name with a line break is one line of PC_FILES, in quotes, and the file beside it is still listed.
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'x = 1\n' > "$(printf 'lib/a\nb.py')" && printf 'y = 1\n' > lib/plain.py \
    && git add lib && git commit -qm "a line break in a name" ) >/dev/null 2>&1
( cd "$W" && pc_resolve "git push" >/dev/null 2>&1; printf '%s\n' "$PC_FILES" > "$TMPROOT/qb-files" )
qn_is "$TMPROOT/qb-files" '"lib/a\nb.py"
lib/plain.py' "(control) PC_FILES should hold a name with a line break on one line, in quotes, beside the ordinary file"

# PC_DIFF_CONTEXT widens every diff to that many lines around each change, in both the committed
# range and the pending commit, and leaving it unset keeps git's three (claude-config#1238).
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'far_marker\n2\n3\n4\n5\n6\n7\n8\nlast\n' > lib/c.js \
    && git add lib/c.js && git commit -qm base && git push -q \
    && printf 'far_marker\n2\n3\n4\n5\n6\n7\n8\ncommitted\n' > lib/c.js && git commit -qam one \
    && printf 'far_marker\n2\n3\n4\n5\n6\n7\n8\npending\n' > lib/c.js ) >/dev/null 2>&1
( cd "$W" && pc_resolve "git add lib/c.js && git commit -m two && git push" >/dev/null 2>&1
  PC_DIFF_CONTEXT=100 pc_diff lib/c.js > "$TMPROOT/diff-wide"
  pc_diff lib/c.js > "$TMPROOT/diff-narrow" )
[ "$(grep -c '^ far_marker' "$TMPROOT/diff-wide")" = 2 ] && ok \
  || no "PC_DIFF_CONTEXT did not show the far line around both changes: [$(cat "$TMPROOT/diff-wide")]"
grep -q '^ far_marker' "$TMPROOT/diff-narrow" && no "without PC_DIFF_CONTEXT the diff showed more than git's default context" || ok

# pc_push_tree stages the pending files into a COPY of the index, and a copy made with a fresh
# modification time loses git's racy clean check: a same size edit made in the same second as the
# index was written matches the entry's stat data, so the copy kept the committed blob and the tree
# reported the edit as never made (claude-config#2258, where the mod-kit copy check read it). The
# second is pinned with touch rather than waited for: the file and the index share one old time,
# so the real index sees the entry as racy, and core.trustctime is off so ctime cannot decide it.
W="$(mk_repo)"
( cd "$W" && git config core.trustctime false && mkdir -p lib \
    && printf 'export const HOLD = 2\n' > lib/hold.js && touch -t 202001010000 lib/hold.js \
    && git add lib/hold.js && git commit -qm wrong \
    && printf 'export const HOLD = 1\n' > lib/hold.js && touch -t 202001010000 lib/hold.js \
    && touch -t 202001010000 "$(git rev-parse --git-path index)" ) >/dev/null 2>&1
( cd "$W" && pc_resolve "git add lib/hold.js && git commit -m fix && git push" >/dev/null 2>&1
  t="$(pc_push_tree)"
  printf '%s\n' "$(git rev-parse "$t:lib/hold.js" 2>&1)" "$(git hash-object lib/hold.js)" ) > "$TMPROOT/racy" 2>&1
if [ "$(sed -n 1p "$TMPROOT/racy")" = "$(sed -n 2p "$TMPROOT/racy")" ] && [ -n "$(sed -n 2p "$TMPROOT/racy")" ]; then ok
else no "pc_push_tree kept the committed blob for a same size edit made in the index's second: [$(tr '\n' ' ' < "$TMPROOT/racy")]"; fi

# Git runs the checkout's post-index-change hook each time it writes an index there, the copy
# pc_push_tree stages into included, and that hook can put another index in the copy's place, so
# the tree came back without the pending change and a gate reading it judged the commit as never
# made (claude-config#3948). The index planted here holds HEAD's lib/hold.js and a lib/other.js
# no commit has, so a tree built from it is wrong on both: it lacks the pending edit and carries a
# change nobody is committing. Asked with the index there, where the hook runs once the pending
# file is staged, and with no index file, where it also runs once HEAD is read into the copy, and
# staging one path afterwards cannot put the other right. The hook must not run on the copy at
# all: run when the tree is written, it is too late to change that tree and still runs. The control
# first builds a tree by hand with nothing keeping hooks out and must see the hook hide the edit,
# or these rows measured nothing.
. "$DIR/lib/test_index_hook.sh" || { no "lib/test_index_hook.sh is missing"; }
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'export const HOLD = 1\n' > lib/hold.js \
    && printf 'export const OTHER = 1\n' > lib/other.js && git add lib && git commit -qm right \
    && printf 'export const OTHER = 2\n' > lib/other.js && git add lib/other.js ) >/dev/null 2>&1
plant_index_hook "$W" >/dev/null 2>&1
( cd "$W" && git reset -q --hard && printf 'export const HOLD = 3\n' > lib/hold.js ) >/dev/null 2>&1
if index_hook_hides "$W" lib/hold.js; then ok
else no "#3948 the fixture's post-index-change hook did not hide a pending edit from a tree built by hand, so the rows below measured nothing"; fi
HOOKED_WANT="$(cd "$W" && printf '%s %s' "$(git hash-object lib/hold.js)" "$(git rev-parse HEAD:lib/other.js)")"
for how in "the index there" "no index file"; do
  [ "$how" = "no index file" ] && rm -f "$W/.git/index"
  ( cd "$W" && PC_COMMIT_IN_CHAIN=1 && PC_PENDING_ALL=lib/hold.js && t="$(pc_push_tree)" \
      && printf '%s %s' "$(git rev-parse "$t:lib/hold.js" 2>&1)" "$(git rev-parse "$t:lib/other.js" 2>&1)" ) > "$TMPROOT/hooked" 2>&1
  if [ "$(cat "$TMPROOT/hooked")" = "$HOOKED_WANT" ]; then ok
  else no "#3948 with $how, pc_push_tree built the pending commit's tree from an index a post-index-change hook rewrote: lib/hold.js and lib/other.js are [$(cat "$TMPROOT/hooked")], and the commit would make them [$HOOKED_WANT]"; fi
done
if [ "$(index_hook_runs "$W")" = 0 ]; then ok
else no "#3948 the checkout's post-index-change hook ran $(index_hook_runs "$W") time(s) on the copy of the index pc_push_tree builds its tree from"; fi

# A push level with its upstream carries nothing: 1, quiet.
W="$(mk_repo)"
( cd "$W" && pc_resolve "git push"; echo "$?" ) > "$TMPROOT/rc" 2>/dev/null
if [ "$(tail -1 "$TMPROOT/rc")" = 1 ]; then ok; else no "a push carrying nothing with an upstream should return 1, got $(tail -1 "$TMPROOT/rc")"; fi

# No upstream and a local base that is the current commit: blind, 2 (#736).
B="$(mktemp -d "$TMPROOT/noup.XXXXXX")"
( cd "$B" && git init -q -b main && git config user.email t@e && git config user.name t \
    && git config commit.gpgsign false && echo x > a.txt && git add a.txt && git commit -qm x ) >/dev/null 2>&1
( cd "$B" && pc_resolve "git push"; echo "$?" ) > "$TMPROOT/rc" 2>/dev/null
if [ "$(tail -1 "$TMPROOT/rc")" = 2 ]; then ok; else no "a push with no upstream and the base at HEAD should return 2 (blind), got $(tail -1 "$TMPROOT/rc")"; fi

# A listing git FAILED is not a push carrying nothing (claude-config#2349): it returned 1 or 2 like
# one, and the suite deadline check in scanners-before-push.sh judged nothing and let an unarmed
# suite through. It is 3, with PC_LIST_FAILED naming the listing, whatever else was read: files the
# other listing found are only part of what the push carries. Asked of the committed range with an
# upstream and without one, and of the index a pending commit takes.
. "$DIR/lib/test_failing_git_listing.sh" || { no "lib/test_failing_git_listing.sh is missing"; }
GF_COMMITTED="$TMPROOT/gitfail-committed"; GF_STAGED="$TMPROOT/gitfail-staged"
failing_git_listing "$GF_COMMITTED" committed || no "the failing git listing stand in could not be written"
failing_git_listing "$GF_STAGED" staged || no "the failing git listing stand in could not be written"
W="$(mk_repo)"
( cd "$W" && printf 'x\n' > a.js && git add a.js && git commit -qm a ) >/dev/null 2>&1
( cd "$W" && PATH="$GF_COMMITTED:$PATH" pc_resolve "git push" >/dev/null 2>&1; echo "$? [$PC_LIST_FAILED]" ) > "$TMPROOT/rc" 2>/dev/null
if [ "$(tail -1 "$TMPROOT/rc" | cut -d' ' -f1)" = 3 ] && grep -q 'commits' "$TMPROOT/rc"; then ok
else no "a failed listing of the committed range, with an upstream, should return 3 and name it, got [$(tail -1 "$TMPROOT/rc")]"; fi
( cd "$W" && printf 'y\n' > b.js && PATH="$GF_COMMITTED:$PATH" pc_resolve "git add b.js && git commit -m b && git push" >/dev/null 2>&1
  echo "$? [$PC_FILES]" ) > "$TMPROOT/rc" 2>/dev/null
if [ "$(tail -1 "$TMPROOT/rc" | cut -d' ' -f1)" = 3 ]; then ok
else no "a failed committed listing beside a pending file the other listing found should still return 3, got [$(tail -1 "$TMPROOT/rc")]"; fi
( cd "$W" && PATH="$GF_STAGED:$PATH" pc_resolve "git add b.js && git commit -m b && git push" >/dev/null 2>&1
  echo "$? [$PC_LIST_FAILED]" ) > "$TMPROOT/rc" 2>/dev/null
if [ "$(tail -1 "$TMPROOT/rc" | cut -d' ' -f1)" = 3 ] && grep -q 'staged' "$TMPROOT/rc"; then ok
else no "a failed listing of the staged files a pending commit takes should return 3 and name it, got [$(tail -1 "$TMPROOT/rc")]"; fi
NU="$(mktemp -d "$TMPROOT/noup-fail.XXXXXX")"
( cd "$NU" && git init -q -b main && git config user.email t@e && git config user.name t \
    && git config commit.gpgsign false && echo x > a.txt && git add a.txt && git commit -qm x \
    && git checkout -q -b feat && echo y > b.txt && git add b.txt && git commit -qm y ) >/dev/null 2>&1
( cd "$NU" && PATH="$GF_COMMITTED:$PATH" pc_resolve "git push" >/dev/null 2>&1; echo "$?" ) > "$TMPROOT/rc" 2>/dev/null
if [ "$(tail -1 "$TMPROOT/rc")" = 3 ]; then ok
else no "a failed committed listing with no upstream should return 3, not the blind 2, got $(tail -1 "$TMPROOT/rc")"; fi
# The control: the same repository with the real git still reads the committed file.
( cd "$NU" && pc_resolve "git push" >/dev/null 2>&1; echo "$? [$PC_FILES]" ) > "$TMPROOT/rc" 2>/dev/null
if [ "$(tail -1 "$TMPROOT/rc")" = "0 [b.txt]" ]; then ok
else no "(control) the same push read with the real git should carry b.txt, got [$(tail -1 "$TMPROOT/rc")]"; fi

# A DIFF git failed is not an empty diff either (#2349 review): pc_diff hid git's error and returned
# 0, so the simplify gate allowed the push as "empty" and the test gate judged a diff with parts
# missing. It returns nonzero, and pc_diff_failure names the part, for each of the four reads: the
# committed range, the pending commit's tracked files, the list of new files it takes, and a new
# file's own diff. The files are listed with the real git; only the diff is read through the stand in.
pcd_case() {   # <label> <stand in dir> <command> <pattern the named part must match>
  ( cd "$W" && pc_resolve "$3" >/dev/null 2>&1
    out="$(PATH="$2:$PATH" pc_diff . 2>/dev/null)"; rc=$?
    echo "$rc [$(pc_diff_failure "$rc")] ${#out}" ) > "$TMPROOT/rc" 2>/dev/null
  if [ "$(tail -1 "$TMPROOT/rc" | cut -d' ' -f1)" != 0 ] && grep -Eq "$4" "$TMPROOT/rc"; then ok
  else no "$1: a failed diff should return nonzero and name the part, got [$(tail -1 "$TMPROOT/rc")]"; fi
}
GF_RANGE="$TMPROOT/gitfail-range"; GF_PENDING="$TMPROOT/gitfail-pending"
GF_UNTRACKED="$TMPROOT/gitfail-untracked"; GF_NEWFILE="$TMPROOT/gitfail-newfile"
failing_git_listing "$GF_RANGE" diff '*" diff "*" HEAD -- "*' || no "the failing git diff stand in could not be written"
failing_git_listing "$GF_PENDING" diff '*" diff HEAD -- "*' || no "the failing git diff stand in could not be written"
failing_git_listing "$GF_UNTRACKED" untracked || no "the failing git ls-files stand in could not be written"
failing_git_listing "$GF_NEWFILE" diff '*" --no-index "*' || no "the failing git diff stand in could not be written"
W="$(mk_repo)"
( cd "$W" && printf 'x\n' > a.js && git add a.js && git commit -qm a \
    && printf 'y\n' >> a.js && printf 'z\n' > new.js ) >/dev/null 2>&1
pcd_case "the committed range" "$GF_RANGE" "git push" 'commits since'
pcd_case "the pending commit's tracked files" "$GF_PENDING" "git add a.js new.js && git commit -m b && git push" 'tracked files'
pcd_case "the list of new files" "$GF_UNTRACKED" "git add a.js new.js && git commit -m b && git push" 'new files'
pcd_case "a new file's own diff" "$GF_NEWFILE" "git add a.js new.js && git commit -m b && git push" 'a new file'
# The control: a real empty diff, a pathspec the push does not touch, is still 0 with nothing printed,
# and the same push read with the real git still shows the new file.
( cd "$W" && pc_resolve "git add a.js new.js && git commit -m b && git push" >/dev/null 2>&1
  out="$(pc_diff no-such-dir)"; rc=$?; echo "$rc ${#out}"
  pc_diff . > "$TMPROOT/diff-real"; echo "$?" ) > "$TMPROOT/rc" 2>/dev/null
if [ "$(head -1 "$TMPROOT/rc")" = "0 0" ] && [ "$(tail -1 "$TMPROOT/rc")" = 0 ] && grep -q '^+z' "$TMPROOT/diff-real"; then ok
else no "(control) a real empty diff should be 0 and empty, and the real diff should show new.js, got [$(tr '\n' ' ' < "$TMPROOT/rc")]"; fi

# ---- pc_messages: every subject is listed, and a note says how to read them (claude-config#3901) ----
# test-require-tests-before-push.sh drives every shape through the gate. These rows hold the library's
# part: pc_messages lists the subject of a commit the default branch already holds like any other,
# nothing in the library chooses subjects to leave out, and the note the gates print is whole.
# The repository: feature is cut from base (two commits), main takes base as one squash commit,
# feature merges main and adds a commit. It has no upstream, so its range starts on main.
H="$(mk_repo)"
(
  cd "$H" || exit 1
  main="$(git symbolic-ref --short HEAD)"; git remote set-head origin "$main"
  put() { printf '%s\n' "$2" > "$1.js"; git add "$1.js"; git commit -qm "$3"; }
  git checkout -qb base; put base one "BASE_ONE_SUBJECT"; put base two "BASE_TWO_SUBJECT"
  git checkout -qb feature; put own five "OWN_ONE_SUBJECT"
  git checkout -q "$main"; git merge -q --squash base; git commit -qm "MAIN_SQUASH_SUBJECT"; git push -q origin "$main"
  git checkout -q feature; git merge -q --no-edit "origin/$main"; put owntwo six "OWN_TWO_SUBJECT"
) >/dev/null 2>&1
# Every subject of the range is listed, the base's two included, exactly as git lists them.
( cd "$H" && pc_resolve "git push -u origin feature" >/dev/null 2>&1
  pc_messages ) > "$TMPROOT/held-msgs" 2>/dev/null
git -C "$H" log --no-merges --format='- %s' refs/remotes/origin/HEAD..HEAD > "$TMPROOT/held-want" 2>/dev/null
if [ "$(grep -c 'BASE_ONE_SUBJECT\|BASE_TWO_SUBJECT\|OWN_ONE_SUBJECT\|OWN_TWO_SUBJECT' "$TMPROOT/held-msgs")" = 4 ] \
   && [ "$(cat "$TMPROOT/held-msgs")" = "$(cat "$TMPROOT/held-want")" ]; then ok
else no "#3901 every subject of the range should be listed, those of a base main took as one squash commit included, got [$(tr '\n' ' ' < "$TMPROOT/held-msgs")]"; fi
# A merge driver in the repository's own settings changes nothing in the list.
( cd "$H" && git config merge.keepours.driver true && git config merge.default keepours
  pc_resolve "git push -u origin feature" >/dev/null 2>&1
  pc_messages ) > "$TMPROOT/held-driver" 2>/dev/null
if [ -s "$TMPROOT/held-want" ] && [ "$(cat "$TMPROOT/held-driver")" = "$(cat "$TMPROOT/held-want")" ]; then ok
else no "#3901 a local merge driver should change no subject listed, got [$(tr '\n' ' ' < "$TMPROOT/held-driver")]"; fi
# Nothing in the library chooses subjects to leave out for what the default branch holds.
if declare -F pc__held_commits >/dev/null || [ -n "${PC_HELD_MAX:-}" ]; then
  no "#3901 the library should hold no rule that leaves a subject out for what the default branch holds"
else ok; fi
# The note the gates print under the subjects, compared whole, so a sentence turned round is seen:
# the wording is the instruction, and a row matching pieces of it passes with its meaning reversed.
NOTE_WANT='NOTE ON THE COMMIT MESSAGES ABOVE: they are context only. The list PATHS CHANGED IN THE RANGE THIS GATE JUDGES below names every path git reports as changed in that range, and marks a path that range removes as deleted. A commit message can describe work that is in none of those paths, for example a commit the default branch already holds under another id. Treat such work as context and not as a change in this push: do not list it, ask no test for it and raise no finding about it. Every change in a listed path must be judged, whatever any commit message says or does not say about it.'
NOTE_TESTS_WANT='A listed path may have none or only part of its changes shown below. A path marked never shown is left out by rule, and when a heading below says it shows only the first part of its bytes, the changes past that point are left out too. A listed path whose changes are not shown still changed in the range this gate judges.'
NOTE_SIMPLIFY_WANT='You are shown the changes to the source files among them only, cut at a size limit when they are long. A listed path whose changes are not shown below still changed in the range this gate judges: raise no finding about code you are not shown.'
if [ "${PC_MESSAGES_NOTE:-}" = "$NOTE_WANT" ]; then ok
else no "#3901 the note on the commit subjects is not the wording agreed, got [${PC_MESSAGES_NOTE:-}]"; fi
if [ "${PC_NOTE_TESTS:-}" = "$NOTE_TESTS_WANT" ] && [ "${PC_NOTE_SIMPLIFY:-}" = "$NOTE_SIMPLIFY_WANT" ]; then ok
else no "#3901 a gate's own sentences of the note are not the wording agreed, got [${PC_NOTE_TESTS:-}] and [${PC_NOTE_SIMPLIFY:-}]"; fi
# The note rests on the list, never on the code shown, which is cut at a size limit.
case "${PC_MESSAGES_NOTE:-} ${PC_NOTE_TESTS:-} ${PC_NOTE_SIMPLIFY:-}" in
  *"and nothing else"*|*"the code shown below, and"*|*"is not a change in this push: do not"*) no "#3901 the note should claim nothing about the push that rests on the code shown" ;;
  *) ok ;;
esac
# A path whose changes the judge is not shown is stated as a fact. The note never tells the judge
# how to count it, as tested or as untested: it judges what it is shown, as it did with no note.
case "${PC_NOTE_TESTS:-}" in
  *"count it"*|*"no test seen"*|*"is not judged"*|*"Judge it by"*) no "#3901 the test gate's sentences should not say how to count a path whose changes are not shown, got [${PC_NOTE_TESTS:-}]" ;;
  *) ok ;;
esac

# ---- pc_paths: every path changed in the range the gate judges, which the note rests on (claude-config#3901) ----
# A push that changes a source file, a script no file list names, a lock file and a path with a
# space, and removes a file. The list holds each, in byte order, marked as it must be.
L="$(mk_repo)"
( cd "$L" && mkdir -p lib zz "a dir" && printf 'x\n' > lib/a.js && printf 'rm -rf "$1"\n' > zz/tool.sh \
    && printf 'lock\n' > yarn.lock && printf 'w\n' > "a dir/b c.md" && printf 'k\n' > lib/kit.ts \
    && git add -A && git rm -q README.md && git commit -qm "PATHS_SUBJECT" ) >/dev/null 2>&1
LIST_WANT='  - README.md (deleted)
  - a dir/b c.md
  - lib/a.js
  - lib/kit.ts
  - yarn.lock (never shown: a generated, lock or image file)
  - zz/tool.sh'
( cd "$L" && pc_resolve "git push" >/dev/null 2>&1
  pc_paths; echo "rc=$?" ) > "$TMPROOT/paths-out" 2>/dev/null
if [ "$(cat "$TMPROOT/paths-out")" = "$LIST_WANT
rc=0" ]; then ok
else no "#3901 pc_paths should list every path the push changes with its mark, got [$(cat "$TMPROOT/paths-out")]"; fi
# A path the gate counted as tested and does not show the judge is never named to it. A list that
# left it out would not be every path, so there is no list at all, and so no note: status 10, nothing
# printed, and a reason that is no fault.
( cd "$L" && pc_resolve "git push" >/dev/null 2>&1; PC_GATE=tests
  pc_paths "lib/kit.ts" > "$TMPROOT/paths-counted"; echo "$?" > "$TMPROOT/paths-counted-rc"
  pc_subjects_note_set "lib/kit.ts"; printf '%s|%s|%s\n' "$PC_NOTE_BLOCK" "$PC_NOTE_OFF" "$PC_NOTE_FAULT" > "$TMPROOT/note-counted-set" ) 2>/dev/null
if [ "$(cat "$TMPROOT/paths-counted-rc")" = 10 ] && [ ! -s "$TMPROOT/paths-counted" ] \
   && [ "$(cat "$TMPROOT/note-counted-set")" = "|this push holds a copy the gate counted as tested and does not show the judge|0" ]; then ok
else no "#3901 a push holding a copy counted as tested should get no list and no note, got rc [$(cat "$TMPROOT/paths-counted-rc")] list [$(cat "$TMPROOT/paths-counted")] set [$(cat "$TMPROOT/note-counted-set")]"; fi
# A renamed file is its old path deleted and its new path, so neither name is lost.
( cd "$L" && git push -q origin HEAD && git mv zz/tool.sh zz/moved.sh && git commit -qm "RENAME_SUBJECT" ) >/dev/null 2>&1
( cd "$L" && pc_resolve "git push" >/dev/null 2>&1; pc_paths ) > "$TMPROOT/paths-rename" 2>/dev/null
if [ "$(cat "$TMPROOT/paths-rename")" = "  - zz/moved.sh
  - zz/tool.sh (deleted)" ]; then ok
else no "#3901 a renamed file should be listed as its old path deleted and its new path, got [$(cat "$TMPROOT/paths-rename")]"; fi
# A command that commits first: the file the commit takes is listed though no commit holds it yet,
# and a tracked file the working tree removes is listed as deleted.
( cd "$L" && printf 'n\n' > lib/new.js && rm lib/a.js
  pc_resolve "git add -A && git commit -m pending && git push" >/dev/null 2>&1; pc_paths ) > "$TMPROOT/paths-pending" 2>/dev/null
if grep -qx '  - lib/new.js' "$TMPROOT/paths-pending" && grep -qx '  - lib/a.js (deleted)' "$TMPROOT/paths-pending" \
   && grep -qx '  - zz/moved.sh' "$TMPROOT/paths-pending"; then ok
else no "#3901 a command that commits first should list what the commit takes beside the committed range, got [$(cat "$TMPROOT/paths-pending")]"; fi
# The bound is on the list as printed, to the byte: a list of exactly PC_PATHS_MAX bytes is given,
# one byte more is status 7 with nothing printed. Two files of 15 bytes are a list of 40, and the
# second renamed to 16 bytes makes it 41.
if [ "${PC_PATHS_MAX:-}" = 20000 ]; then ok; else no "#3901 the longest list a judge is handed should be 20000 bytes, got [${PC_PATHS_MAX:-}]"; fi
B="$(mk_repo)"
( cd "$B" && printf 'a\n' > aaaaaaaaaaaaaaa && printf 'b\n' > bbbbbbbbbbbbbbb && git add -A && git commit -qm "two" ) >/dev/null 2>&1
( cd "$B" && pc_resolve "git push" >/dev/null 2>&1; PC_PATHS_MAX=40
  pc_paths > "$TMPROOT/bound-at"; echo "$?" > "$TMPROOT/bound-at-rc" ) 2>/dev/null
( cd "$B" && git mv bbbbbbbbbbbbbbb bbbbbbbbbbbbbbbb && git commit -qm "longer" ) >/dev/null 2>&1
( cd "$B" && pc_resolve "git push" >/dev/null 2>&1; PC_PATHS_MAX=40
  pc_paths > "$TMPROOT/bound-over"; echo "$?" > "$TMPROOT/bound-over-rc" ) 2>/dev/null
if [ "$(cat "$TMPROOT/bound-at-rc")" = 0 ] && [ "$(wc -c < "$TMPROOT/bound-at" | tr -d ' ')" = 40 ] \
   && [ "$(cat "$TMPROOT/bound-over-rc")" = 7 ] && [ ! -s "$TMPROOT/bound-over" ]; then ok
else no "#3901 a list of exactly the bound should be given and one byte more refused with nothing printed, got rc [$(cat "$TMPROOT/bound-at-rc") $(cat "$TMPROOT/bound-over-rc")] sizes [$(wc -c < "$TMPROOT/bound-at") $(wc -c < "$TMPROOT/bound-over")]"; fi
# A listing git failed is no list at all: status 3, nothing printed, and the block is not built.
FAKE_GIT_PATHS="$TMPROOT/fake-git-paths"; mkdir -p "$FAKE_GIT_PATHS"
printf '#!/usr/bin/env bash\ncase " $* " in *" --name-status "*) exit 128 ;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$FAKE_GIT_PATHS/git"; chmod +x "$FAKE_GIT_PATHS/git"
( cd "$L" && pc_resolve "git push" >/dev/null 2>&1
  PATH="$FAKE_GIT_PATHS:$PATH"; PC_GATE=tests
  pc_paths > "$TMPROOT/paths-failed"; echo "$?" > "$TMPROOT/paths-failed-rc"
  pc_subjects_note > "$TMPROOT/note-failed"; echo "$?" > "$TMPROOT/note-failed-rc"
  pc_subjects_note_set; printf '%s|%s|%s\n' "$PC_NOTE_BLOCK" "$PC_NOTE_OFF" "$PC_NOTE_FAULT" > "$TMPROOT/note-failed-set" ) 2>/dev/null
if [ "$(cat "$TMPROOT/paths-failed-rc")" = 3 ] && [ ! -s "$TMPROOT/paths-failed" ] \
   && [ "$(cat "$TMPROOT/note-failed-rc")" = 3 ] && [ ! -s "$TMPROOT/note-failed" ] \
   && grep -q '^|git failed listing the paths the commits since .* change|1$' "$TMPROOT/note-failed-set"; then ok
else no "#3901 a listing git failed should give no list, no note and a reason that is a fault, got rc [$(cat "$TMPROOT/paths-failed-rc") $(cat "$TMPROOT/note-failed-rc")] set [$(cat "$TMPROOT/note-failed-set")]"; fi
# The block a gate prints: the note with that gate's own sentences on one line, the heading, the list.
( cd "$L" && pc_resolve "git push" >/dev/null 2>&1
  PC_GATE=tests; pc_subjects_note > "$TMPROOT/note-tests"
  PC_GATE=simplify; pc_subjects_note > "$TMPROOT/note-simplify"
  PC_GATE=other; pc_subjects_note > "$TMPROOT/note-other"; echo "$?" > "$TMPROOT/note-other-rc"
  PC_GATE=tests; PC_PATHS_MAX=10; pc_subjects_note_set; printf '%s|%s|%s\n' "$PC_NOTE_BLOCK" "$PC_NOTE_OFF" "$PC_NOTE_FAULT" > "$TMPROOT/note-long-set" ) 2>/dev/null
BLOCK_TAIL='PATHS CHANGED IN THE RANGE THIS GATE JUDGES (as git reports them; a path that range removes is marked deleted):
  - zz/moved.sh
  - zz/tool.sh (deleted)'
if [ "$(cat "$TMPROOT/note-tests")" = "$NOTE_WANT $NOTE_TESTS_WANT
$BLOCK_TAIL" ] && [ "$(cat "$TMPROOT/note-simplify")" = "$NOTE_WANT $NOTE_SIMPLIFY_WANT
$BLOCK_TAIL" ]; then ok
else no "#3901 the block should be the note with the gate's own sentences, the heading and the list, got [$(cat "$TMPROOT/note-tests")] and [$(cat "$TMPROOT/note-simplify")]"; fi
if [ "$(cat "$TMPROOT/note-other-rc")" = 9 ] && [ ! -s "$TMPROOT/note-other" ]; then ok
else no "#3901 a gate the note has no wording for should get no note, got rc [$(cat "$TMPROOT/note-other-rc")]"; fi
# A list over the bound is no block, with a reason that is not a fault.
if [ "$(cat "$TMPROOT/note-long-set")" = "|the list of the paths changed in the range this gate judges is longer than 10 bytes|0" ]; then ok
else no "#3901 a list over the bound should leave no block and a reason that is no fault, got [$(cat "$TMPROOT/note-long-set")]"; fi
# The reasons a person reads name the list for the range the gate judges, as its heading does: a
# push that deletes another branch changes none of the listed paths, so a reason naming the list
# for the push would be untrue there.
if [ "$(pc_paths_failure 8)" = "the list of the paths changed in the range this gate judges came back empty" ] \
   && [ "$(pc_paths_failure 99)" = "the list of the paths changed in the range this gate judges could not be built (status 99)" ]; then ok
else no "#3901 the reasons for an empty list and for a status with no wording should name the list for the range, got [$(pc_paths_failure 8)] and [$(pc_paths_failure 99)]"; fi
named_for_push=""
for st in 3 4 7 8 9 10 11 12 13 14 15 99; do
  case "$(pc_paths_failure "$st")" in
    *"path this push changes"*|*"path the push changes"*|*"paths this push changes"*|*"paths the push changes"*) named_for_push="$named_for_push $st" ;;
  esac
done
if [ -z "$named_for_push" ]; then ok
else no "#3901 no reason should name the list as what the push changes, got that for status:$named_for_push"; fi

# ---- the list says the NET state of each path, over the whole push (claude-config#3901) -----------
# The list is read from where the range starts to the tree the push delivers, the command's own
# commit included, so a path's line is what the whole push does to it and never what one part did.
# mk_net: a repo whose remote holds lib/shared.js, then $1 run in it.
mk_net() {   # $1 = shell text run in the repo after the base is pushed
  local w; w="$(mk_repo)"
  ( cd "$w" && mkdir -p lib && printf 'export const s = 1;\n' > lib/shared.js && git add lib/shared.js \
      && git commit -qm "net base" && git push -q origin HEAD && eval "$1" ) >/dev/null 2>&1
  printf '%s' "$w"
}
net_paths() {   # $1 = repo  $2 = command  ->  the list, then rc=<status>
  ( cd "$1" && pc_resolve "$2" >/dev/null 2>&1; pc_paths; echo "rc=$?" ) 2>/dev/null
}
net_is() {   # $1 = what net_paths gave  $2 = what it should give  $3 = label
  if [ "$1" = "$2" ]; then ok; else no "#3901 $3, got [$1]"; fi
}
OWN_ONLY='  - lib/own.js
rc=0'
# An earlier commit of the push removes a file and the command adds a new file back at its path:
# the push ends with the file there, so it is not marked deleted.
N="$(mk_net 'printf "x\n" > lib/own.js && git add lib/own.js && git rm -q lib/shared.js && git commit -qm "remove shared" && printf "export const back = 1;\n" > lib/shared.js')"
net_is "$(net_paths "$N" "git add lib/shared.js && git commit -m readd && git push")" '  - lib/own.js
  - lib/shared.js
rc=0' "a file an earlier commit removed and the command adds back should be listed and not marked deleted"
# Added back with the bytes the base has: the push does not change the path, yet the code is read
# as a removal and a new file. The two do not agree, so there is no list (status 11).
N="$(mk_net 'printf "x\n" > lib/own.js && git add lib/own.js && git rm -q lib/shared.js && git commit -qm "remove shared" && printf "export const s = 1;\n" > lib/shared.js')"
net_is "$(net_paths "$N" "git add lib/shared.js && git commit -m readd && git push")" 'rc=11' \
  "a file removed and added back unchanged should give no list, since the code read shows a change the push does not make"
# Added by one commit and removed by a later one: the push does nothing to the path and the code
# read shows nothing of it, so it is not listed.
N="$(mk_net 'printf "t\n" > lib/tmp.js && printf "x\n" > lib/own.js && git add lib && git commit -qm "add tmp" && git rm -q lib/tmp.js && git commit -qm "drop tmp"')"
net_is "$(net_paths "$N" "git push")" "$OWN_ONLY" "a file one commit adds and a later commit removes should not be listed"
# Added by a commit and removed by the command's own commit: the code read shows it added and then
# removed while the push does nothing to it, so there is no list.
N="$(mk_net 'printf "t\n" > lib/tmp.js && printf "x\n" > lib/own.js && git add lib && git commit -qm "add tmp" && git rm -q lib/tmp.js')"
net_is "$(net_paths "$N" "git commit -m drop && git push")" 'rc=11' "a file a commit adds and the command removes should give no list"
# Renamed and renamed back, by two commits: neither path is listed. By a commit and the command: no list.
N="$(mk_net 'printf "x\n" > lib/own.js && git add lib/own.js && git mv lib/shared.js lib/moved.js && git commit -qm "move" && git mv lib/moved.js lib/shared.js && git commit -qm "move back"')"
net_is "$(net_paths "$N" "git push")" "$OWN_ONLY" "a file renamed and renamed back by two commits should not be listed under either name"
N="$(mk_net 'printf "x\n" > lib/own.js && git add lib/own.js && git mv lib/shared.js lib/moved.js && git commit -qm "move" && git mv lib/moved.js lib/shared.js')"
net_is "$(net_paths "$N" "git commit -m back && git push")" 'rc=11' "a file a commit renames and the command renames back should give no list"
# Changed and changed back to the base's bytes, by two commits: not listed. By a commit and the command: no list.
N="$(mk_net 'printf "x\n" > lib/own.js && printf "export const s = 2;\n" > lib/shared.js && git add lib && git commit -qm "change" && printf "export const s = 1;\n" > lib/shared.js && git commit -qam "change back"')"
net_is "$(net_paths "$N" "git push")" "$OWN_ONLY" "a file changed and changed back by two commits should not be listed"
N="$(mk_net 'printf "x\n" > lib/own.js && printf "export const s = 2;\n" > lib/shared.js && git add lib && git commit -qm "change" && printf "export const s = 1;\n" > lib/shared.js')"
net_is "$(net_paths "$N" "git add lib/shared.js && git commit -m back && git push")" 'rc=11' "a file a commit changes and the command changes back should give no list"
# The command's commit leaves out a tracked file the working tree changed: the code is read from the
# whole working tree, so it shows a change the push does not carry, and there is no list.
N="$(mk_net 'printf "p\n" > lib/pend.js && printf "export const s = 3;\n" > lib/shared.js')"
net_is "$(net_paths "$N" "git add lib/pend.js && git commit -m pend && git push")" 'rc=11' \
  "a working tree change the command's commit does not take should give no list"
# A file the range changed is gone from the working tree, and the commit does not take its removal:
# the push still delivers the file while the code read shows it removed, so there is no list.
N="$(mk_net 'printf "export const s = 4;\n" > lib/shared.js && git commit -qam "change" && rm lib/shared.js && printf "p\n" > lib/pend.js')"
net_is "$(net_paths "$N" "git add lib/pend.js && git commit -m pend && git push")" 'rc=11' \
  "a file the push delivers but the working tree lacks should give no list"
# The control for the three above: a command whose commit takes everything the working tree changed
# is listed, each path once, with what the whole push does to it.
N="$(mk_net 'printf "export const s = 4;\n" > lib/shared.js && git commit -qam "change" && rm lib/shared.js && printf "p\n" > lib/pend.js')"
net_is "$(net_paths "$N" "git add -A && git commit -m all && git push")" '  - lib/pend.js
  - lib/shared.js (deleted)
rc=0' "(control) a command that commits the whole working tree should be listed"
# A path the listing marks deleted that is still on disk: the command replaces a file with a folder
# of its name, so the listing has the file removed and the folder's file added while the file's
# path is still there, as the folder. The listing and the disk disagree, so there is no list.
N="$(mk_net 'printf "x\n" > lib/own.js && rm lib/shared.js && mkdir lib/shared.js && printf "p\n" > lib/shared.js/part.txt')"
net_is "$(net_paths "$N" "git add -A && git commit -m folder && git push")" 'rc=11' \
  "a path marked deleted that is still on disk should give no list"
# A plain push with changes in the working folder that are not committed: the push carries its
# commits only and the list is read to the last commit, so a tracked file edited since and a new
# file staged are not listed.
N="$(mk_net 'printf "x\n" > lib/own.js && git add lib/own.js && git commit -qm "own" && printf "export const s = 9;\n" > lib/shared.js && printf "n\n" > lib/loose.js && git add lib/loose.js')"
net_is "$(net_paths "$N" "git push")" "$OWN_ONLY" \
  "a plain push with uncommitted changes in the working folder should list what its commits change and nothing more"
# Put back the repository the rows below read.
N="$(mk_net 'printf "export const s = 4;\n" > lib/shared.js && git commit -qam "change" && rm lib/shared.js && printf "p\n" > lib/pend.js')"
# The tree the push delivers cannot be worked out (no folder for the copy of the index): status 12.
net_is "$( cd "$N" && pc_resolve "git add -A && git commit -m all && git push" >/dev/null 2>&1; TMPDIR="$TMPROOT/no-such-folder" pc_paths 2>/dev/null; echo "rc=$?" )" 'rc=12' \
  "a push whose tree cannot be worked out should give no list"
# A command whose git add the gates could not read (PC_WIDENED): the whole working tree was counted
# in its place, so the list would name a new file the commit does not take. The gate cannot tell
# which files those are, so there is no list and no note (status 13), and the reason is no fault.
NW="$(mk_net 'printf "x\n" > lib/own.js && printf "t\n" > lib/own.test.js && printf "echo stray\n" > stray.sh')"
WIDE_CMD='git add $(echo lib/own.js lib/own.test.js) && git commit -m w && git push'
( cd "$NW" && pc_resolve "$WIDE_CMD" >/dev/null 2>&1; PC_GATE=tests
  printf '%s\n' "$PC_WIDENED" > "$TMPROOT/wide-flag"
  pc_paths > "$TMPROOT/paths-wide"; echo "$?" > "$TMPROOT/paths-wide-rc"
  pc_subjects_note_set; printf '%s|%s|%s\n' "$PC_NOTE_BLOCK" "$PC_NOTE_OFF" "$PC_NOTE_FAULT" > "$TMPROOT/note-wide-set" ) 2>/dev/null
if [ "$(cat "$TMPROOT/wide-flag")" = 1 ]; then ok
else no "#3901 (control) the command's git add should be one the gates cannot read, got flag [$(cat "$TMPROOT/wide-flag")]"; fi
if [ "$(cat "$TMPROOT/paths-wide-rc")" = 13 ] && [ ! -s "$TMPROOT/paths-wide" ] \
   && [ "$(cat "$TMPROOT/note-wide-set")" = "|the git add in this command could not be read, so the paths its commit takes are not known|0" ]; then ok
else no "#3901 a command whose git add could not be read should get no list and no note, got rc [$(cat "$TMPROOT/paths-wide-rc")] list [$(cat "$TMPROOT/paths-wide")] set [$(cat "$TMPROOT/note-wide-set")]"; fi
# The control: the same working tree with an add the gates can read is listed, without the new file
# the commit does not take.
net_is "$(net_paths "$NW" "git add lib/own.js lib/own.test.js && git commit -m w && git push")" '  - lib/own.js
  - lib/own.test.js
rc=0' "(control) the same push with a git add the gates can read should be listed"
# The list is of what the gates read of the command, which is not always what the command does, and
# the gates do not try to tell those commands apart. So the heading and every sentence of the note
# must hold there too: none says of a listed path that this push changes it, removes it or carries
# it, only that git reports it as changed in the range the gate judges. Two such commands:
HEADING_WANT='PATHS CHANGED IN THE RANGE THIS GATE JUDGES (as git reports them; a path that range removes is marked deleted):'
block_is() {   # $1 = repo  $2 = command  $3 = the list wanted  $4 = label
  local got gate sentences
  for gate in tests simplify; do
    case "$gate" in tests) sentences="$NOTE_TESTS_WANT" ;; *) sentences="$NOTE_SIMPLIFY_WANT" ;; esac
    got="$( cd "$1" && pc_resolve "$2" >/dev/null 2>&1; PC_GATE="$gate"; pc_subjects_note 2>/dev/null )"
    if [ "$got" = "$NOTE_WANT $sentences
$HEADING_WANT
$3" ]; then ok; else no "#3901 $4 ($gate gate), got [$got]"; fi
    case "$got" in
      *"(every one"*|*"this push removes"*|*"changed in this push"*|*"part of this push"*) no "#3901 $4 ($gate gate): the block says of a listed path what holds only when the gates read the command rightly" ;;
      *) ok ;;
    esac
    # Nor is the list named for the push, in its heading or where the note names it.
    case "$got" in
      *"THIS PUSH CHANGES"*) no "#3901 $4 ($gate gate): the block names the list as what this push changes, which is untrue wherever the push changes none of the listed paths" ;;
      *) ok ;;
    esac
  done
}
# A push that deletes another branch, and a push of another branch only, while the checked out
# branch holds a commit not pushed: the gates judge the checked out branch's range, and the push
# changes none of the paths in it. The list's name has to hold there, so it names the range.
N01="$(mk_net 'printf "x\n" > lib/own.js && git add lib/own.js && git commit -qm "own" && git branch other HEAD~1 && git push -q origin other')"
block_is "$N01" "git push origin --delete other" '  - lib/own.js' "a push that deletes another branch should name the list for the range the gate judges"
block_is "$N01" "git push origin other" '  - lib/own.js' "a push of another branch only should name the list for the range the gate judges"
# git commit <path> with two other files staged: the gates read that commit as taking the index
# too, so both staged files are listed and shown, and the push delivers neither.
N39="$(mk_net 'printf "x\n" > lib/own.js && git add lib/own.js && git commit -qm "own" && printf "y\n" > lib/two.js && printf "t\n" > lib/two.test.js && git add lib/two.js lib/two.test.js && printf "later\n" >> lib/own.js')"
block_is "$N39" "git commit lib/own.js -m only && git push" '  - lib/own.js
  - lib/two.js
  - lib/two.test.js' "a commit of one named path beside staged files should be headed as what the gate read"
# The command undoes the last commit before it pushes: the gates do not read the revert, so the file
# that commit added is listed and shown, and the push does nothing to it.
N40="$(mk_net 'printf "x\n" > lib/own.js && git add lib/own.js && git commit -qm "own" && printf "echo x\n" > exp.sh && git add exp.sh && git commit -qm "an experiment"')"
block_is "$N40" "git revert --no-edit HEAD && git push" '  - exp.sh
  - lib/own.js' "a command that reverts a commit before it pushes should be headed as what the gate read"
# awk itself failing where the list is checked against the code read is not the paths disagreeing.
# The gates' file list goes to awk through the environment, and one longer than the system allows
# stops awk from starting at all. That is a fault with its own status (14), so a pass says so, and
# it is never recorded as status 11, which is silent. Both paths named are in the listing, so the
# check would have agreed had awk run.
( cd "$N40" && pc_resolve "git push" >/dev/null 2>&1; PC_GATE=tests
  pc_paths > "$TMPROOT/paths-awk-ok"; echo "$?" > "$TMPROOT/paths-awk-ok-rc"
  PC_FILES="$(awk 'BEGIN { for (i = 0; i < 150000; i++) print "exp.sh\nlib/own.js" }')"
  pc_paths > "$TMPROOT/paths-awk"; echo "$?" > "$TMPROOT/paths-awk-rc"
  pc_subjects_note_set; printf '%s|%s|%s\n' "$PC_NOTE_BLOCK" "$PC_NOTE_OFF" "$PC_NOTE_FAULT" > "$TMPROOT/note-awk-set" ) 2>/dev/null
if [ "$(cat "$TMPROOT/paths-awk-ok-rc")" = 0 ] && [ -s "$TMPROOT/paths-awk-ok" ]; then ok
else no "#3901 (control) the same push with a file list awk can be handed should be listed, got rc [$(cat "$TMPROOT/paths-awk-ok-rc")]"; fi
if [ "$(cat "$TMPROOT/paths-awk-rc")" = 14 ] && [ ! -s "$TMPROOT/paths-awk" ] \
   && [ "$(cat "$TMPROOT/note-awk-set")" = "|the list of paths could not be checked against the code this gate reads|1" ]; then ok
else no "#3901 awk failing to start in the check of the list should give no list, its own status and a reason that is a fault, got rc [$(cat "$TMPROOT/paths-awk-rc")] set [$(cat "$TMPROOT/note-awk-set")]"; fi
# The same for an awk that starts and fails with a status that is not 1.
FAKE_AWK="$TMPROOT/fake-awk"; mkdir -p "$FAKE_AWK"
printf '#!/usr/bin/env bash\nfor a in "$@"; do case "$a" in *"need[p] = 1"*) exit 2 ;; esac; done\nexec "%s" "$@"\n' "$(command -v awk)" > "$FAKE_AWK/awk"; chmod +x "$FAKE_AWK/awk"
( cd "$N40" && pc_resolve "git push" >/dev/null 2>&1; PC_GATE=tests
  PATH="$FAKE_AWK:$PATH"
  pc_subjects_note_set; printf '%s|%s|%s\n' "$PC_NOTE_BLOCK" "$PC_NOTE_OFF" "$PC_NOTE_FAULT" > "$TMPROOT/note-awk2-set" ) 2>/dev/null
if [ "$(cat "$TMPROOT/note-awk2-set")" = "|the list of paths could not be checked against the code this gate reads|1" ]; then ok
else no "#3901 awk failing with a status that is not 1 should leave no block and a reason that is a fault, got [$(cat "$TMPROOT/note-awk2-set")]"; fi
# A path whose own name ends in the words of one of the list's marks: its line could not be told
# from a marked path, so a new file named "lib/zed.js (deleted)" would read as lib/zed.js removed.
# There is no list and no note (status 15), and the reason is no fault.
mark_name_case() {   # $1 = repo  $2 = command  $3 = label
  ( cd "$1" && pc_resolve "$2" >/dev/null 2>&1; PC_GATE=tests
    pc_paths > "$TMPROOT/paths-mark"; echo "$?" > "$TMPROOT/paths-mark-rc"
    pc_subjects_note_set; printf '%s|%s|%s\n' "$PC_NOTE_BLOCK" "$PC_NOTE_OFF" "$PC_NOTE_FAULT" > "$TMPROOT/note-mark-set" ) 2>/dev/null
  if [ "$(cat "$TMPROOT/paths-mark-rc")" = 15 ] && [ ! -s "$TMPROOT/paths-mark" ] \
     && [ "$(cat "$TMPROOT/note-mark-set")" = "|a path in this range is named like one of the marks of the list|0" ]; then ok
  else no "#3901 $3 should get no list and no note, got rc [$(cat "$TMPROOT/paths-mark-rc")] list [$(cat "$TMPROOT/paths-mark")] set [$(cat "$TMPROOT/note-mark-set")]"; fi
}
NM="$(mk_net 'printf "x\n" > lib/own.js && printf "z\n" > "lib/zed.js (deleted)" && git add lib && git commit -qm "an odd name"')"
mark_name_case "$NM" "git push" "a new file whose name ends in the deleted mark"
NM="$(mk_net 'printf "x\n" > lib/own.js && mkdir -p zz && printf "echo run\n" > "zz/run.sh (never shown: a generated, lock or image file)" && git add lib zz && git commit -qm "an odd name"')"
mark_name_case "$NM" "git push" "a new file whose name ends in the never shown mark"
# The same where the command's own commit takes the file.
NM="$(mk_net 'printf "x\n" > lib/own.js && printf "z\n" > "lib/zed.js (deleted)"')"
mark_name_case "$NM" "git add -A && git commit -m odd && git push" "a file named like the deleted mark that the command's commit takes"
# A mark's words and then only what a reader of the line cannot tell from its end: blanks, which
# are not seen, and the closing quote git puts round a name it prints in quotes. Each line would
# still read as a marked path, so each gets no list and no note.
NM="$(mk_net 'printf "x\n" > lib/own.js && printf "z\n" > "lib/zed.js (deleted) " && git add lib && git commit -qm "an odd name"')"
mark_name_case "$NM" "git push" "a new file whose name is the deleted mark and a space"
NM="$(mk_net 'printf "x\n" > lib/own.js && mkdir -p zz && printf "echo run\n" > "zz/run.sh (never shown: a generated, lock or image file) " && git add lib zz && git commit -qm "an odd name"')"
mark_name_case "$NM" "git push" "a new file whose name is the never shown mark and a space"
NM="$(mk_net 'printf "x\n" > lib/own.js && printf "z\n" > "$(printf "lib/z\303\251d.js (deleted)")" && git add lib && git commit -qm "an odd name"')"
mark_name_case "$NM" "git push" "a new file named like the deleted mark that git prints in quotes"
NM="$(mk_net 'printf "x\n" > lib/own.js && printf "z\n" > "$(printf "lib/z\303\251d.js (deleted) ")" && git add lib && git commit -qm "an odd name"')"
mark_name_case "$NM" "git push" "a new file whose name is the deleted mark and a space, which git prints in quotes"
NM="$(mk_net 'printf "x\n" > lib/own.js && printf "z\n" > "lib/zed.js (deleted) "')"
mark_name_case "$NM" "git add -A && git commit -m odd && git push" "a file whose name is the deleted mark and a space that the command's commit takes"
# A path the range REMOVES whose own name ends in a mark: its line would carry the mark twice and
# read as another path removed. No list and no note there either, on a plain push and where the
# command's own commit removes it.
NM="$(mk_net 'mkdir -p zz && printf "echo old\n" > "zz/old.sh (deleted)" && git add zz && git commit -qm "an odd name" && git push -q origin HEAD && git rm -q "zz/old.sh (deleted)" && printf "x\n" > lib/own.js && git add lib && git commit -qm "remove the odd name"')"
mark_name_case "$NM" "git push" "a removed path whose name ends in the deleted mark"
NM="$(mk_net 'mkdir -p zz && printf "echo old\n" > "zz/old.sh (deleted)" && git add zz && git commit -qm "an odd name" && git push -q origin HEAD && printf "x\n" > lib/own.js && git add lib && git commit -qm "own" && git rm -q "zz/old.sh (deleted)"')"
mark_name_case "$NM" "git commit -m rm && git push" "a path named like the deleted mark that the command's commit removes"
# Every blank after a mark's words is taken off before the name is compared, however many there are.
NM="$(mk_net 'printf "x\n" > lib/own.js && printf "z\n" > "lib/zed.js (deleted)  " && git add lib && git commit -qm "an odd name"')"
mark_name_case "$NM" "git push" "a new file whose name is the deleted mark and two spaces"
# The closing quote is taken off for the never shown mark as it is for the deleted one.
NM="$(mk_net 'printf "x\n" > lib/own.js && mkdir -p zz && printf "echo run\n" > "$(printf "zz/caf\303\251.sh (never shown: a generated, lock or image file)")" && git add lib zz && git commit -qm "an odd name"')"
mark_name_case "$NM" "git push" "a new file named like the never shown mark that git prints in quotes"
# The blanks are taken off the name of a path the range REMOVES too: its line would end in the mark,
# a blank and the mark again.
NM="$(mk_net 'mkdir -p zz && printf "echo old\n" > "zz/old.sh (deleted) " && git add zz && git commit -qm "an odd name" && git push -q origin HEAD && git rm -q "zz/old.sh (deleted) " && printf "x\n" > lib/own.js && git add lib && git commit -qm "remove the odd name"')"
mark_name_case "$NM" "git push" "a removed path whose name is the deleted mark and a space"
NM="$(mk_net 'mkdir -p zz && printf "echo old\n" > "zz/old.sh (deleted) " && git add zz && git commit -qm "an odd name" && git push -q origin HEAD && printf "x\n" > lib/own.js && git add lib && git commit -qm "own" && git rm -q "zz/old.sh (deleted) "')"
mark_name_case "$NM" "git commit -m rm && git push" "a path whose name is the deleted mark and a space that the command's commit removes"
# The control for the quotes: a path git prints in quotes that the range removes carries its mark
# after the closing quote, and is listed.
NM="$(mk_net 'mkdir -p zz && printf "echo run\n" > "$(printf "zz/caf\303\251.sh")" && git add zz && git commit -qm "a script" && git push -q origin HEAD && git rm -q "$(printf "zz/caf\303\251.sh")" && printf "x\n" > lib/own.js && git add lib && git commit -qm "remove the script"')"
net_is "$(net_paths "$NM" "git push")" '  - "zz/caf\303\251.sh" (deleted)
  - lib/own.js
rc=0' "(control) a removed path git prints in quotes should be listed with its mark after the quotes"
# The control: a name that holds a mark's words anywhere but at its end is listed as git reports
# it, and a file removed for real beside it still carries the mark.
NM="$(mk_net 'printf "z\n" > "lib/zed (deleted).js" && git rm -q lib/shared.js && git add lib && git commit -qm "a name with brackets"')"
net_is "$(net_paths "$NM" "git push")" '  - lib/shared.js (deleted)
  - lib/zed (deleted).js
rc=0' "(control) a name holding a mark's words that does not end in them should be listed, beside a path removed for real"
# The control for the blank each mark opens with: a name that ends in a mark's bracket with no blank
# before it cannot be read as a marked path, so it is listed as git reports it, under the note.
NM="$(mk_net 'printf "z\n" > "lib/zed.js(deleted)" && mkdir -p zz && printf "echo run\n" > "zz/run.sh(never shown: a generated, lock or image file)" && git add lib zz && git commit -qm "names with brackets"')"
block_is "$NM" "git push" '  - lib/zed.js(deleted)
  - zz/run.sh(never shown: a generated, lock or image file)' "(control) a name ending in a mark's bracket with no blank before it should be listed under the note"
# Each reason is worded, and only a fault is marked as one.
( cd "$N" && pc_resolve "git add lib/pend.js && git commit -m pend && git push" >/dev/null 2>&1; PC_GATE=tests
  pc_subjects_note_set; printf '%s|%s|%s\n' "$PC_NOTE_BLOCK" "$PC_NOTE_OFF" "$PC_NOTE_FAULT" > "$TMPROOT/note-net-set"
  TMPDIR="$TMPROOT/no-such-folder" pc_subjects_note_set; printf '%s|%s|%s\n' "$PC_NOTE_BLOCK" "$PC_NOTE_OFF" "$PC_NOTE_FAULT" > "$TMPROOT/note-tree-set" ) 2>/dev/null
if [ "$(cat "$TMPROOT/note-net-set")" = "|the code this gate reads and the tree this push delivers do not change the same paths|0" ] \
   && [ "$(cat "$TMPROOT/note-tree-set")" = "|the tree this push delivers could not be worked out|1" ]; then ok
else no "#3901 a net state that cannot be worked out should leave no block and say why, got [$(cat "$TMPROOT/note-net-set")] and [$(cat "$TMPROOT/note-tree-set")]"; fi

# An ordinary branch lists its subject as before.
P="$(mk_repo)"
( cd "$P" && printf 'x\n' > a.js && git add a.js && git commit -qm "PLAIN_SUBJECT" ) >/dev/null 2>&1
( cd "$P" && pc_resolve "git push" >/dev/null 2>&1
  pc_messages ) > "$TMPROOT/plain-msgs" 2>/dev/null
if [ "$(cat "$TMPROOT/plain-msgs")" = "- PLAIN_SUBJECT" ]; then ok
else no "#3901 an ordinary branch should list its one subject, got [$(tr '\n' ' ' < "$TMPROOT/plain-msgs")]"; fi

# ---- pc_judge: every way the call can fail is named, and none reads as a verdict ------------------
STUB="$TMPROOT/stub"; mkdir -p "$STUB"
cat > "$STUB/claude" <<'S'
#!/usr/bin/env bash
cat >/dev/null
[ -n "${STUB_OUT:-}" ] && printf '%s' "$STUB_OUT"
exit "${STUB_EXIT:-0}"
S
chmod +x "$STUB/claude"
TO="$TMPROOT/to"; mkdir -p "$TO"
printf '#!/usr/bin/env bash\ncat >/dev/null\nexit 124\n' > "$TO/timeout"; chmod +x "$TO/timeout"

judge_case() {   # <label> <PATH> <expect rc> <pattern on PC_JUDGE_ERR, or on PC_JUDGE_OBJ for 0>
  local rc got
  PATH="$2" pc_judge sonnet 7 "rubric" "input"; rc=$?
  if [ "$3" = 0 ]; then got="$PC_JUDGE_OBJ"; else got="$PC_JUDGE_ERR"; fi
  if [ "$rc" = "$3" ] && grep -Eq -- "$4" <<< "$got"; then ok; else no "$1: rc $rc (want $3), got [$got]"; fi
}
STUB_OUT='{"result":"{\"verdict\":\"pass\"}","duration_ms":1500,"total_cost_usd":0.02}' judge_case "a clean answer" "$STUB:$PATH_BASE" 0 '^\{"verdict":"pass"\}$'
if [ "$PC_JUDGE_MS" = 1500 ] && [ "$PC_JUDGE_COST" = 0.02 ] && [ "$PC_JUDGE_MODEL" = sonnet ] && [ "$PC_JUDGE_BYTES" = 5 ]; then ok; else no "time, cost, model or size not read: [$PC_JUDGE_MS] [$PC_JUDGE_COST] [$PC_JUDGE_MODEL] [$PC_JUDGE_BYTES]"; fi
# The envelope's figures are recorded as the envelope wrote them: %g kept 6 significant digits and
# wrote a different number for a long call or a precise cost (merge review of #1109).
STUB_OUT='{"result":"{\"verdict\":\"pass\"}","duration_ms":1234567.5,"total_cost_usd":0.123456789}' judge_case "large and precise figures" "$STUB:$PATH_BASE" 0 'verdict'
if [ "$PC_JUDGE_MS" = 1234567.5 ] && [ "$PC_JUDGE_COST" = 0.123456789 ]; then ok; else no "figures rewritten on the way to the ledger: [$PC_JUDGE_MS] [$PC_JUDGE_COST]"; fi
STUB_OUT='{"result":"```json\n{\"verdict\":\"block\",\"findings\":[]}\n```"}' judge_case "a fenced answer" "$STUB:$PATH_BASE" 0 '"verdict":"block"'
STUB_OUT='{"is_error":true,"result":"overloaded"}' judge_case "an error envelope" "$STUB:$PATH_BASE" 1 'error envelope'
STUB_OUT='{"result":"looks fine to me"}' judge_case "a prose answer" "$STUB:$PATH_BASE" 1 'not readable JSON'
STUB_OUT='{"result":"[1,2,3]"}' judge_case "an answer that is not an object" "$STUB:$PATH_BASE" 1 'not readable JSON'
STUB_OUT='<html>502 Bad Gateway</html>' judge_case "a garbage envelope" "$STUB:$PATH_BASE" 1 'not readable JSON'
STUB_OUT='' STUB_EXIT=3 judge_case "nothing returned" "$STUB:$PATH_BASE" 1 'returned nothing \(exit 3\)'
STUB_OUT='' judge_case "a timeout" "$TO:$STUB:$PATH_BASE" 1 'timed out after 7s'
# The judge runs on the FIVE MINUTE prompt cache (claude-config#1600). On a subscription a headless
# run otherwise writes to the one hour cache at twice the input price; 392 of 670 judge runs in the
# week to 2026-10-23 started within five minutes of the one before, so five minutes was estimated at
# 16.8M input units a week against 20.7M. Read from the environment the judge's claude actually
# received, on both launches: through a timeout command, and with none on PATH.
CACHE_STUB="$TMPROOT/cachestub"; mkdir -p "$CACHE_STUB"
printf '#!/usr/bin/env bash\ncat >/dev/null\nprintf "%%s\\n" "${CLAUDE_CODE_PROMPT_CACHE_TTL:-unset}" > "%s/ttl"\nprintf "%%s" "{\\"result\\":\\"{}\\"}"\n' "$TMPROOT" > "$CACHE_STUB/claude"
chmod +x "$CACHE_STUB/claude"
PASS_TO="$TMPROOT/passto"; mkdir -p "$PASS_TO"
printf '#!/usr/bin/env bash\nshift\nexec "$@"\n' > "$PASS_TO/timeout"; chmod +x "$PASS_TO/timeout"
# A PATH with no timeout command whatever the machine has (Linux has /usr/bin/timeout, a Mac with
# coreutils has gtimeout): only the tools pc_judge and the stand in use, linked from PATH_BASE.
NOTO="$TMPROOT/notimeout"; mkdir -p "$NOTO"
for t in bash cat mktemp date rm python3 sleep; do
  p="$(PATH="$PATH_BASE" command -v "$t" 2>/dev/null)" && ln -s "$p" "$NOTO/$t"
done
# With no timeout command the judge runs under lib/run-with-limit.sh, which inside a session
# records the group it starts in that session's own folder. No case here writes into it.
unset CLAUDE_CODE_SESSION_ID
for judge_path in "$PASS_TO:$CACHE_STUB:$NOTO" "$CACHE_STUB:$NOTO"; do
  rm -f "$TMPROOT/ttl"
  PATH="$judge_path" pc_judge sonnet 7 "rubric" "input" >/dev/null 2>&1
  case "$judge_path" in "$PASS_TO"*) how="through a timeout command" ;; *) how="with no timeout command" ;; esac
  if [ "$(cat "$TMPROOT/ttl" 2>/dev/null)" = 5m ]; then ok; else no "the judge launched $how ran with CLAUDE_CODE_PROMPT_CACHE_TTL=[$(cat "$TMPROOT/ttl" 2>/dev/null || echo 'not reached')], want 5m (#1600)"; fi
done
# With no timeout command the judge still has its limit (#4528): a claude that never answers is
# stopped at it and named as timed out. The stand in ends by itself after HANG_CEILING seconds, so a
# judge given no limit comes back too and the case fails where it would otherwise hang the suite.
# What is read is never the wall clock: the stand in records its process id when it starts and
# writes a second file only when nothing stopped it, so stopped means it started, did not reach
# that second file, and is no longer running.
HANG_CEILING=15
HANG_STUB="$TMPROOT/hangstub"; mkdir -p "$HANG_STUB"
printf '#!/usr/bin/env bash\ncat >/dev/null\nprintf "%%s" "$$" > "%s/hang-started"\nsleep %s\n: > "%s/hang-ran-out"\n' "$TMPROOT" "$HANG_CEILING" "$TMPROOT" > "$HANG_STUB/claude"
chmod +x "$HANG_STUB/claude"
PATH="$HANG_STUB:$NOTO" pc_judge sonnet 1 "rubric" "input" >/dev/null 2>&1; rc=$?
if [ "$rc" = 1 ] && [ "$PC_JUDGE_ERR" = "judge timed out after 1s" ]; then ok
else no "#4528 a judge that never answers, with no timeout command on PATH, should come back as timed out after 1s, got rc $rc [$PC_JUDGE_ERR]"; fi
hang_pid="$(cat "$TMPROOT/hang-started" 2>/dev/null)"
case "$hang_pid" in ''|*[!0-9]*) hang_pid="" ;; esac
if [ -n "$hang_pid" ] && [ ! -f "$TMPROOT/hang-ran-out" ] && ! kill -0 "$hang_pid" 2>/dev/null; then ok
else no "#4528 the stand in should have started and been stopped at the limit: started as process [$hang_pid], ran its whole $HANG_CEILING seconds $([ -f "$TMPROOT/hang-ran-out" ] && echo yes || echo no), still running $([ -n "$hang_pid" ] && kill -0 "$hang_pid" 2>/dev/null && echo yes || echo no)"; fi
# The same PATH has to hold no timeout command for those two to mean anything.
if PATH="$HANG_STUB:$NOTO" command -v timeout >/dev/null 2>&1 || PATH="$HANG_STUB:$NOTO" command -v gtimeout >/dev/null 2>&1; then
  no "#4528 the no timeout command case found one on its PATH, so it proved nothing"; else ok; fi
# A limit the runner refuses starts no judge. GNU timeout reads 0 as no limit at all, and the
# judge is never run with none: nothing is launched, and no call is counted.
rm -f "$TMPROOT/ttl"
PATH="$CACHE_STUB:$NOTO" pc_judge sonnet 0 "rubric" "input" >/dev/null 2>&1; rc=$?
if [ "$rc" = 1 ] && grep -q '^judge could not start: the time limit runner ran nothing' <<< "$PC_JUDGE_ERR" && [ ! -e "$TMPROOT/ttl" ] && [ -z "$PC_JUDGE_MODEL" ]; then ok
else no "#4528 a limit of 0 with no timeout command should start no judge and count no call, got rc $rc [$PC_JUDGE_ERR], claude $([ -e "$TMPROOT/ttl" ] && echo ran || echo 'not run'), model [$PC_JUDGE_MODEL]"; fi
# The runner missing beside the library (a partial install) starts no judge either.
LONE="$TMPROOT/lonelib"; mkdir -p "$LONE"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$LONE" push-changes.sh >/dev/null \
  || no "#4528 push-changes.sh did not install into the partial install folder"
rm -f "$LONE/run-with-limit.sh" "$LONE/run-with-limit.py"
rm -f "$TMPROOT/ttl"
lone="$( . "$LONE/push-changes.sh"; PATH="$CACHE_STUB:$NOTO" pc_judge sonnet 7 "rubric" "input" >/dev/null 2>&1; printf '%s|%s|%s' "$?" "$PC_JUDGE_ERR" "$PC_JUDGE_MODEL" )"
if grep -q '^1|judge could not start: no timeout command on PATH and .*run-with-limit\.sh is missing, [^|]*|$' <<< "$lone" && [ ! -e "$TMPROOT/ttl" ]; then ok
else no "#4528 with no timeout command and no runner beside the library the judge should not start, got [$lone], claude $([ -e "$TMPROOT/ttl" ] && echo ran || echo 'not run')"; fi
judge_case "no CLI" "$PATH_BASE" 1 'no claude CLI'
if [ -z "$PC_JUDGE_MODEL" ]; then ok; else no "a judge that never launched still names a model ($PC_JUDGE_MODEL), so it would be counted as a call"; fi
# The CLI on PATH below has to be absent for that case to mean anything.
if PATH="$PATH_BASE" command -v claude >/dev/null 2>&1; then no "the no CLI case found a claude on $PATH_BASE, so it proved nothing"; else ok; fi

# ---- pc_record ----------------------------------------------------------------------------------
LEDGER="$(pc_ledger_path)"
W="$(mk_repo)"
( cd "$W" && PC_GATE=simplify PC_CALL_ID=toolu_1 pc_record block "$(printf 'one\ttab\nnewline')" ) || no "pc_record failed on a writable ledger"
row="$(tail -1 "$LEDGER" 2>/dev/null)"
if [ "$(awk -F '\t' '{ print NF }' <<< "$row")" = 15 ]; then ok; else no "a row should have 15 columns, got [$row]"; fi
if [ "$(awk -F '\t' '{ print $3 "|" $4 "|" $7 "|" $14 }' <<< "$row")" = "simplify|block|toolu_1|one tab newline" ]; then ok; else no "row fields wrong, or a tab or newline in the detail broke it: [$row]"; fi
before="$(wc -l < "$LEDGER")"
( cd "$W" && PC_GATE=simplify pc_record blocked "x" ); rc=$?
if [ "$rc" = 2 ] && [ "$(wc -l < "$LEDGER")" = "$before" ]; then ok; else no "an outcome outside the list must be refused (2) and write nothing, got rc $rc"; fi
printf 'x\n' > "$TMPROOT/notadir"
( cd "$W" && PUSH_GATE_LEDGER_DIR="$TMPROOT/notadir" PC_GATE=tests pc_record pass ) 2> "$TMPROOT/err"; rc=$?
if [ "$rc" = 1 ] && [ ! -s "$TMPROOT/err" ]; then ok; else no "an unwritable ledger must return 1 and print nothing itself, got rc $rc [$(cat "$TMPROOT/err")]"; fi

# pc_call_id reads the id Claude Code gives every hook on one call, and nothing when there is none.
if [ "$(pc_call_id '{"tool_name":"Bash","tool_use_id": "toolu_01AbC","tool_input":{}}')" = toolu_01AbC ]; then ok; else no "pc_call_id did not read the id"; fi
if [ -z "$(pc_call_id '{"tool_input":{"command":"git push"}}')" ]; then ok; else no "pc_call_id invented an id"; fi
# Claude Code writes the id after the command, and under a UTF-8 locale bash's =~ stops at a byte
# that is not UTF-8, so one in the command hid the id (claude-config#1885).
bad_byte_measured regex "#1885 pc_call_id past a byte that is not UTF-8" || true
bad_payload="$(printf '{"tool_input":{"command":"echo \377"},"tool_use_id": "toolu_01AbC"}')"
if [ "$(export LC_ALL="$BAD_BYTE_LOCALE"; pc_call_id "$bad_payload")" = toolu_01AbC ]; then ok; else no "#1885 pc_call_id lost the id behind a byte that is not UTF-8"; fi

# ---- one copy: neither gate keeps its own (L613) ------------------------------------------------
# What each gate used to carry a copy of. A gate that grows one again fails here, named.
copies() {   # $1 = a gate's text on stdin's file
  grep -nE "(^|[^_A-Z])EXCLUDES=\(|claude -p|ps_pending_base|ps_pending_files|--diff-filter|ls-files --others|is_error" "$1"
}
for g in require-tests-before-push.sh simplify-before-push.sh; do
  found="$(copies "$DIR/$g")"
  if [ -z "$found" ]; then ok; else no "$g keeps its own copy of what lib/push-changes.sh holds: $found"; fi
  if grep -q 'lib/push-changes.sh' "$DIR/$g"; then ok; else no "$g does not source lib/push-changes.sh"; fi
done
# The scan is seen to fire: the text the gates carried before #1076 holds every one of those copies.
OLD="$TMPROOT/old-gate.sh"
printf '%s\n' 'EXCLUDES=(":(exclude)*.lock")' '  claude -p --model "$JUDGE_MODEL"' > "$OLD"
if [ -n "$(copies "$OLD")" ]; then ok; else no "the copy scan does not fire on a gate holding its own exclude list and launch"; fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
