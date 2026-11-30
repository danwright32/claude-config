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
for t in bash cat mktemp date rm python3; do
  p="$(PATH="$PATH_BASE" command -v "$t" 2>/dev/null)" && ln -s "$p" "$NOTO/$t"
done
for judge_path in "$PASS_TO:$CACHE_STUB:$NOTO" "$CACHE_STUB:$NOTO"; do
  rm -f "$TMPROOT/ttl"
  PATH="$judge_path" pc_judge sonnet 7 "rubric" "input" >/dev/null 2>&1
  case "$judge_path" in "$PASS_TO"*) how="through a timeout command" ;; *) how="with no timeout command" ;; esac
  if [ "$(cat "$TMPROOT/ttl" 2>/dev/null)" = 5m ]; then ok; else no "the judge launched $how ran with CLAUDE_CODE_PROMPT_CACHE_TTL=[$(cat "$TMPROOT/ttl" 2>/dev/null || echo 'not reached')], want 5m (#1600)"; fi
done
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

# ---- one place asks git for a merge (claude-config#3908) ------------------------------------------
# The merge that sets main's changes apart is asked alone, through ps__alone in lib/push-scope.sh.
# A call asked in the checkout is answered by whatever merge driver is set there, so one such call
# is allowed and no other: the one line in lib/push-scope.sh that asks the checkout for the same
# merge to COMPARE it with the one asked alone (claude-config#3939). What that call prints is never
# the tree a gate judges from, which the rows of test-merged-apart.sh hold. Every hook and every
# library a hook names is read; a library only test suites name is not a hook's, and is left out
# by that measure rather than by a list.
merge_calls() {   # $1 = a hooks folder: its lines that run merge-tree with an option, comments left out
  local f u lib users hits
  for f in "$1"/*.sh "$1"/*.py "$1"/lib/*.sh "$1"/lib/*.py; do
    [ -f "$f" ] || continue
    case "${f##*/}" in test-*|test_*) continue ;; esac
    hits="$(awk -v f="${f#"$1"/}" '/merge-tree[[:space:]]+-/ && $0 !~ /^[[:space:]]*#/ { print f ": " $0 }' "$f")"
    [ -n "$hits" ] || continue
    # Only a library holding a call is looked up among the hooks, so the scan is one pass per file.
    case "$f" in
      "$1"/lib/*)
        lib="${f##*/}"; users=""
        for u in "$1"/*.sh "$1"/*.py "$1"/lib/*.sh "$1"/lib/*.py; do
          [ -f "$u" ] && [ "$u" != "$f" ] || continue
          case "${u##*/}" in test-*|test_*) continue ;; esac
          if grep -qF -- "$lib" "$u"; then users=1; break; fi
        done
        [ -n "$users" ] || continue ;;
    esac
    printf '%s\n' "$hits"
  done
}
# What merge_calls may print: the call asked alone, once, and at most once the one line that asks
# the checkout to compare, spelled exactly as here, indentation and all. Prints what is wrong with
# a listing, or nothing.
COMPARE_CALL='lib/push-scope.sh:   out="$(git merge-tree --write-tree --no-messages "$start" "$m" 2>/dev/null)"; rc=$?'
merge_calls_fault() {   # $1 = what merge_calls printed
  local line alone=0 compare=0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    case "$line" in
      "lib/push-scope.sh: "*'ps__alone "$alone" "$objs" merge-tree --write-tree'*) alone=$((alone+1)) ;;
      "$COMPARE_CALL") compare=$((compare+1)) ;;
      *) printf 'a merge is asked for in the checkout, and it is not the one call that compares: %s\n' "$line"; return 0 ;;
    esac
  done <<< "$1"
  if [ "$alone" != 1 ]; then printf 'the merge asked alone, through ps__alone in lib/push-scope.sh, is there %s times, not once\n' "$alone"; return 0; fi
  if [ "$compare" -gt 1 ]; then printf 'the checkout is asked to compare %s times, not once\n' "$compare"; fi
}
found="$(merge_calls "$DIR")"
fault="$(merge_calls_fault "$found")"
if [ -n "$found" ] && [ -z "$fault" ]; then ok
else no "#3908 the hooks ask git for a merge alone, in lib/push-scope.sh, and the checkout at most once to compare: ${fault:-no call found} (found: $found)"; fi
# The verdict is seen to fire. The two allowed calls alone pass; so does the call asked alone by
# itself. A third call fails, whatever it is: the compare call written twice, the same words in
# another file, the compare call with one more option, or the call asked alone missing.
ALONE_CALL='lib/push-scope.sh:   out="$(ps__alone "$alone" "$objs" merge-tree --write-tree --no-messages "$start" "$m" 2>/dev/null)"; rc=$?'
if [ -z "$(merge_calls_fault "$ALONE_CALL"$'\n'"$COMPARE_CALL")" ] && [ -z "$(merge_calls_fault "$ALONE_CALL")" ]; then ok
else no "#3939 the merge verdict refuses the two calls it is meant to allow: $(merge_calls_fault "$ALONE_CALL"$'\n'"$COMPARE_CALL")"; fi
for third in "$COMPARE_CALL" \
             'check-deferrals.sh:   out="$(git merge-tree --write-tree --no-messages "$start" "$m" 2>/dev/null)"; rc=$?' \
             'lib/push-scope.sh:   out="$(git merge-tree --write-tree --no-messages --allow-unrelated-histories "$start" "$m" 2>/dev/null)"; rc=$?' \
             'lib/push-scope.sh:   tree="$(git merge-tree --write-tree "$start" "$m")"'; do
  if [ -n "$(merge_calls_fault "$ALONE_CALL"$'\n'"$COMPARE_CALL"$'\n'"$third")" ]; then ok
  else no "#3939 the merge verdict allows a third merge call: $third"; fi
done
if [ -n "$(merge_calls_fault "$ALONE_CALL"$'\n''lib/push-scope.sh:   tree="$(git merge-tree --write-tree "$start" "$m")"')" ]; then ok
else no "#3939 the merge verdict allows a second call in the checkout that is not the one that compares"; fi
if [ -n "$(merge_calls_fault "$COMPARE_CALL")" ]; then ok
else no "#3939 the merge verdict allows the checkout to be asked where the merge asked alone is gone"; fi
# The scan is seen to fire: a gate asking git for the merge in the checkout, and a library a hook
# names doing the same, are each found; the same library named by no hook is not.
SCAN="$TMPROOT/merge-scan"; mkdir -p "$SCAN/lib"
printf '%s\n' '# git merge-tree --write-tree in a comment is not a call' 'out="$(git merge-tree --write-tree --no-messages "$a" "$b")"' > "$SCAN/some-gate.sh"
printf '%s\n' 'tree="$(git merge-tree --write-tree "$a" "$b")"' > "$SCAN/lib/helper.sh"
printf '%s\n' 'tree="$(git merge-tree --write-tree "$a" "$b")"' > "$SCAN/test-some-gate.sh"
if [ "$(merge_calls "$SCAN")" = 'some-gate.sh: out="$(git merge-tree --write-tree --no-messages "$a" "$b")"' ]; then ok
else no "#3908 the merge scan reads a gate's call, and neither its comment, a test suite, nor a library no hook names: $(merge_calls "$SCAN")"; fi
printf '%s\n' '. "$HOOK_DIR/lib/helper.sh"' >> "$SCAN/some-gate.sh"
case "$(merge_calls "$SCAN")" in
  *'lib/helper.sh: tree="$(git merge-tree --write-tree "$a" "$b")"'*) ok ;;
  *) no "#3908 the merge scan does not read a library once a hook names it: $(merge_calls "$SCAN")" ;;
esac

# Where git cannot be asked alone no merge is asked for, and no tree is built to stand in for it:
# the push is refused (claude-config#3939). A tree built through an index is whatever the
# checkout's hook leaves in each index git writes there, and a tree with files left out, or the
# empty tree, reads to a gate as a state the repository was never in. So lib/push-scope.sh holds
# no call that reads a tree into an index, changes one or writes one out, asked in the checkout
# or alone, and none that hashes a tree of its own. The option of merge-tree that shares a name
# with one of them is not such a call.
index_calls() {   # $1 = a file: its lines that run read-tree, update-index, write-tree, mktree or hash-object, comments left out
  awk '/(git|ps__alone)[^|;]*[[:space:]](read-tree|update-index|write-tree|mktree|hash-object)([[:space:]]|[)"]|$)/ && $0 !~ /^[[:space:]]*#/ { sub(/^[[:space:]]+/, ""); print }' "$1"
}
found="$(index_calls "$DIR/lib/push-scope.sh")"
if [ -z "$found" ]; then ok
else no "#3939 lib/push-scope.sh builds no tree of its own, so it holds no read-tree, update-index, write-tree, mktree or hash-object call: $found"; fi
# The names of what built those trees are gone with them, comments aside.
gone="$(awk '!/^[[:space:]]*#/ && /ps__stricter_tree|ps__tree_with|ps__apart_strict/ { print }' "$DIR/lib/push-scope.sh")"
if [ -z "$gone" ]; then ok
else no "#3939 lib/push-scope.sh no longer holds the functions that built a tree to stand in for a merge: $gone"; fi
# Every answer that names a tree names one git merge-tree wrote: the only line that prints an
# answer starting with apart prints the tree the merge asked alone gave.
aparts="$(awk '!/^[[:space:]]*#/ && /printf .apart / { sub(/^[[:space:]]+/, ""); print }' "$DIR/lib/push-scope.sh")"
if [ "$aparts" = "printf 'apart %s %s\\n' \"\$tree\" \"\$m\"" ]; then ok
else no "#3939 lib/push-scope.sh prints one answer that names a tree, the merge asked alone: $aparts"; fi
# The scan is seen to fire on a call asked in the checkout, on one asked alone and on the empty
# tree hashed, and to leave a comment and merge-tree's option alone.
printf '%s\n' '# git read-tree in a comment is not a call' 'git read-tree "$start"' 'ps__alone "$dir" "$objs" read-tree "$start"' \
  't="$(GIT_INDEX_FILE="$idx" git write-tree)"' 'out="$(git merge-tree --write-tree "$a" "$b")"' \
  'strict="$(git hash-object -t tree /dev/null 2>/dev/null)"' > "$SCAN/index-calls.sh"
found="$(index_calls "$SCAN/index-calls.sh")"
if [ "$found" = 'git read-tree "$start"'$'\n''ps__alone "$dir" "$objs" read-tree "$start"'$'\n''t="$(GIT_INDEX_FILE="$idx" git write-tree)"'$'\n''strict="$(git hash-object -t tree /dev/null 2>/dev/null)"' ]; then ok
else no "#3939 the index scan finds a call asked in the checkout, one asked alone and the empty tree hashed, and neither a comment nor merge-tree's option: $found"; fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
