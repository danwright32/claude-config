#!/usr/bin/env bash
# Tests for lib/touched-suites.sh, the one reading of which suites a change touches (claude-config#4432).
#
# The merge helper picks the suites the checks left untested that a pull request touches (#3312), and
# claude-sync's receive picks the installed suites the files a pull wrote touch. Both read the same
# rule from this library, so the two can never decide differently about one change (L370).
#
# This suite holds the rule itself on small trees: a suite whose own file changed, a suite naming a
# changed file by the shortest end of its path no other file has, a name followed by more of a name
# is not a mention, a deleted file named against the tree it was deleted from, and a file no suite
# can name alone (its whole path ends another's, or it is not in the tree at all) said, never passed
# over.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
pass=0; fail=0
check(){   # $1 = name  $2 = a command string that succeeds when the check holds  [$3 = output to show]
  if eval "$2"; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1"
    [ -n "${3:-}" ] && printf '%s\n' "$3" | sed -n '1,30p' | sed 's/^/    /'
  fi
  return 0
}

. "$DIR/lib/touched-suites.sh" 2>/dev/null || true
if ! command -v touched_suites_pick >/dev/null 2>&1; then
  echo "FAIL: lib/touched-suites.sh is missing or defines no touched_suites_pick"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/touched-suites.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# A tree of eight files. Three suites: one names lib/a.sh by its key, one names b.sh where only
# b-two.sh follows it (not a mention), one names nothing.
P="$WORK/one"; mkdir -p "$P/root/hooks/lib" "$P/root/tools"
printf '%s\n' hooks/lib/a.sh hooks/b.sh hooks/b-two.sh hooks/test-one.sh hooks/test-two.sh hooks/test-three.sh \
  hooks/DESIGN.md DESIGN.md > "$P/tree"
printf '#!/usr/bin/env bash\n. "$HERE/lib/a.sh"\n' > "$P/root/hooks/test-one.sh"
printf '#!/usr/bin/env bash\nbash "$HERE/b-two.sh"\n' > "$P/root/hooks/test-two.sh"
printf '#!/usr/bin/env bash\necho nothing\n' > "$P/root/hooks/test-three.sh"
printf '%s\n' hooks/test-one.sh hooks/test-two.sh hooks/test-three.sh > "$P/paths"

# 1. a changed library is named by its key, and a name running on is not a mention
printf '%s\n' hooks/lib/a.sh hooks/b.sh > "$P/changed"; : > "$P/deleted"
touched_suites_pick "$P" "$P/root" "this pull"; rc=$?
check "the pick succeeds on a tree it can read" "[ $rc -eq 0 ]"
check "the suite naming a changed file by its key is chosen, saying which file" \
  "grep -qxF \"\$(printf 'hooks/test-one.sh\tnames hooks/lib/a.sh')\" '$P/chosen'" "$(cat "$P/chosen" 2>&1)"
check "a suite naming b-two.sh is not taken for naming b.sh" "! grep -q '^hooks/test-two.sh' '$P/chosen'" "$(cat "$P/chosen" 2>&1)"
check "a suite naming nothing changed is not chosen" "! grep -q '^hooks/test-three.sh' '$P/chosen'"
check "nothing is said to be unnameable when every changed file has a key" "[ ! -s '$P/cannot' ]" "$(cat "$P/cannot" 2>&1)"

# 2. a suite whose own file changed is chosen for that, in the words of the caller
printf '%s\n' hooks/test-three.sh > "$P/changed"
touched_suites_pick "$P" "$P/root" "this pull"
check "a suite whose own file changed is chosen, as changed by the caller's change" \
  "grep -qxF \"\$(printf 'hooks/test-three.sh\tchanged by this pull')\" '$P/chosen'" "$(cat "$P/chosen" 2>&1)"

# 3. a file whose whole path ends another's has no key, and is said
printf '%s\n' DESIGN.md > "$P/changed"
touched_suites_pick "$P" "$P/root" "this pull"
check "a file whose whole path ends another's is listed as one no suite can name" \
  "grep -q '^DESIGN.md' '$P/cannot'" "$(cat "$P/cannot" 2>&1)"

# 4. a file that is not in the tree at all has no key either, even when its end matches one file
printf '%s\n' settings.json > "$P/changed"
printf '%s\n' hooks/lib/settings.json >> "$P/tree"
touched_suites_pick "$P" "$P/root" "this pull"
check "a changed file missing from the tree is listed as one no suite can name" \
  "grep -q '^settings.json' '$P/cannot'" "$(cat "$P/cannot" 2>&1)"

# 5. a deleted file is named against the tree it was deleted from
: > "$P/changed"; printf '%s\n' hooks/lib/gone.sh > "$P/deleted"
cp "$P/tree" "$P/tree.base"; printf '%s\n' hooks/lib/gone.sh >> "$P/tree.base"
printf '#!/usr/bin/env bash\n. "$HERE/lib/gone.sh"\n' > "$P/root/hooks/test-three.sh"
touched_suites_pick "$P" "$P/root" "this pull"
check "a suite naming a deleted file is chosen, saying the caller's change deletes it" \
  "grep -qxF \"\$(printf 'hooks/test-three.sh\tnames hooks/lib/gone.sh, which this pull deletes')\" '$P/chosen'" "$(cat "$P/chosen" 2>&1)"

# 6. a tree that cannot be read is refused as changed files no suite can be named for
rm -f "$P/tree"; printf '%s\n' hooks/lib/a.sh > "$P/changed"; : > "$P/deleted"
touched_suites_pick "$P" "$P/root" "this pull" 2>/dev/null; rc=$?
check "a tree that cannot be read returns 2, the changed files could not be named" "[ $rc -eq 2 ]" "rc=$rc"
cp "$P/tree.base" "$P/tree"; rm -f "$P/tree.base"; printf '%s\n' hooks/lib/gone.sh > "$P/deleted"
touched_suites_pick "$P" "$P/root" "this pull" 2>/dev/null; rc=$?
check "a deleted file with no tree it was deleted from returns 3" "[ $rc -eq 3 ]" "rc=$rc"
: > "$P/deleted"; mv "$P/paths" "$P/paths.kept"
touched_suites_pick "$P" "$P/root" "this pull" 2>/dev/null; rc=$?
check "a list of suites that cannot be read returns 4" "[ $rc -eq 4 ]" "rc=$rc"
mv "$P/paths.kept" "$P/paths"

R="$WORK/real"; mkdir -p "$R"; : > "$R/deleted"
( cd "$DIR" && find . -name __pycache__ -prune -o -type f -print | sed 's|^\./||' | LC_ALL=C sort ) > "$R/tree"
guarded="$(cd "$DIR" && grep -l '^gmg_world$' test-*.sh)"
check "#5662 the suites that send merges through the guard on gh are found" \
  "[ $(printf '%s\n' "$guarded" | grep -c .) -ge 7 ]" "$guarded"
printf '%s\n' $guarded > "$R/paths"
for asked in bin/gh lib/gh-merge-gates-harness.sh lib/merge-selector.py work_names_publish_gate.py block-red-merge.sh check-work-names-merge.sh pr-review-gate.sh require-changelog-tag.sh require-verification-run.sh; do
  printf '%s\n' "$asked" > "$R/changed"
  touched_suites_pick "$R" "$DIR" "this change"; rc=$?
  missed="$(awk -F'\t' -v why="names $asked" '$2 == why { print $1 }' "$R/chosen" | LC_ALL=C sort | LC_ALL=C comm -23 <(printf '%s\n' $guarded | LC_ALL=C sort) -)"
  check "#5662 a change to $asked, which the guard on gh asks, selects every suite that sends merges through it" \
    "[ $rc -eq 0 ] && [ -z '$missed' ]" "rc=$rc; not selected: $missed"
done
while IFS='|' read -r lib suites; do
  printf '%s\n' "$lib" > "$R/changed"
  printf '%s\n' $suites > "$R/paths"
  touched_suites_pick "$R" "$DIR" "this change"; rc=$?
  for s in $suites; do
    got="$(awk -F'\t' -v s="$s" -v why="names $lib" '$1 == s && $2 == why { print "chosen" }' "$R/chosen")"
    check "#5662 a change to $lib selects $s, which tests it through its harness" \
      "[ $rc -eq 0 ] && [ '$got' = chosen ]" "rc=$rc; chosen: $(tr '\t' ' ' < "$R/chosen")"
  done
done <<'PAIRS'
lib/merge-ahead.sh|test-merge-ahead-line.sh test-merge-ahead-line-turn.sh test-merge-ahead-line-kills-record.sh test-merge-ahead-line-kills.sh test-merge-ahead-line-kills-sweep.sh test-merge-ahead-line-opening.sh
lib/merge-ahead-line-harness.sh|test-merge-ahead-line.sh test-merge-ahead-line-turn.sh test-merge-ahead-line-kills-record.sh test-merge-ahead-line-kills.sh test-merge-ahead-line-kills-sweep.sh test-merge-ahead-line-opening.sh
lib/merge-script-route-harness.sh|test-merge-script-route.sh test-merge-script-route-lost.sh test-merge-script-route-cost.sh test-merge-script-route-records.sh
lib/merge-target.sh|test-merge-script-route.sh test-merge-script-route-lost.sh test-merge-script-route-cost.sh test-merge-script-route-records.sh
lib/push-scope.sh|test-merge-script-route.sh test-merge-script-route-lost.sh test-merge-script-route-cost.sh test-merge-script-route-records.sh
lib/shell-words.py|test-merge-script-route.sh test-merge-script-route-lost.sh test-merge-script-route-cost.sh test-merge-script-route-records.sh
lib/merge-first-words.sh|test-merge-script-route.sh test-merge-script-route-lost.sh test-merge-script-route-cost.sh test-merge-script-route-records.sh
lib/script-run-words.sh|test-merge-script-route.sh test-merge-script-route-lost.sh test-merge-script-route-cost.sh test-merge-script-route-records.sh
lib/merge-script-route-gates-harness.sh|test-merge-script-route.sh test-merge-script-route-lost.sh
lib/merge-gates.sh|test-merge-script-route.sh test-merge-script-route-lost.sh
lib/settings-file.sh|test-merge-script-route.sh test-merge-script-route-lost.sh
lib/merge-push-route-harness.sh|test-merge-push-route-zsh.sh test-merge-push-route-zsh-counts.sh test-merge-file-word.sh test-merge-file-word-cost.sh test-merge-file-word-untried.sh test-merge-file-word-zsh.sh test-merge-push-route-zsh-gates.sh test-merge-push-route-zsh-gates-push.sh test-merge-push-route-zsh-gates-words.sh test-merge-push-route-zsh-gates-quoted.sh test-merge-push-route-zsh-gates-quoted-curl.sh test-merge-push-route-zsh-gates-quoted-push.sh test-merge-push-route-zsh-gates-untold.sh test-merge-push-route-gates.sh test-merge-push-route-gates-front.sh test-merge-push-route-gates-pipe.sh test-merge-push-route-gates-undone.sh test-merge-file-word-gates.sh test-gh-merge-gates.sh test-gh-merge-gates-files.sh test-gh-merge-gates-addresses.sh test-gh-merge-gates-pairs.sh test-gh-merge-gates-twos.sh test-gh-merge-gates-stdin.sh test-gh-merge-gates-copy.sh
lib/shell-words.py|test-merge-push-route-zsh.sh test-merge-push-route-zsh-counts.sh test-merge-file-word.sh test-merge-file-word-cost.sh test-merge-file-word-untried.sh test-merge-file-word-zsh.sh test-merge-push-route-zsh-gates.sh test-merge-push-route-zsh-gates-push.sh test-merge-push-route-zsh-gates-words.sh test-merge-push-route-zsh-gates-quoted.sh test-merge-push-route-zsh-gates-quoted-curl.sh test-merge-push-route-zsh-gates-quoted-push.sh test-merge-push-route-zsh-gates-untold.sh test-merge-push-route-gates.sh test-merge-push-route-gates-front.sh test-merge-push-route-gates-pipe.sh test-merge-push-route-gates-undone.sh test-merge-file-word-gates.sh test-gh-merge-gates.sh test-gh-merge-gates-files.sh test-gh-merge-gates-addresses.sh test-gh-merge-gates-pairs.sh test-gh-merge-gates-twos.sh test-gh-merge-gates-stdin.sh test-gh-merge-gates-copy.sh
lib/merge-target.sh|test-merge-push-route-zsh.sh test-merge-push-route-zsh-counts.sh test-merge-file-word.sh test-merge-file-word-cost.sh test-merge-file-word-untried.sh test-merge-file-word-zsh.sh test-merge-push-route-zsh-gates.sh test-merge-push-route-zsh-gates-push.sh test-merge-push-route-zsh-gates-words.sh test-merge-push-route-zsh-gates-quoted.sh test-merge-push-route-zsh-gates-quoted-curl.sh test-merge-push-route-zsh-gates-quoted-push.sh test-merge-push-route-zsh-gates-untold.sh test-merge-push-route-gates.sh test-merge-push-route-gates-front.sh test-merge-push-route-gates-pipe.sh test-merge-push-route-gates-undone.sh test-merge-file-word-gates.sh test-gh-merge-gates.sh test-gh-merge-gates-files.sh test-gh-merge-gates-addresses.sh test-gh-merge-gates-pairs.sh test-gh-merge-gates-twos.sh test-gh-merge-gates-stdin.sh test-gh-merge-gates-copy.sh
lib/push-scope.sh|test-merge-push-route-zsh.sh test-merge-push-route-zsh-counts.sh test-merge-file-word.sh test-merge-file-word-cost.sh test-merge-file-word-untried.sh test-merge-file-word-zsh.sh test-merge-push-route-zsh-gates.sh test-merge-push-route-zsh-gates-push.sh test-merge-push-route-zsh-gates-words.sh test-merge-push-route-zsh-gates-quoted.sh test-merge-push-route-zsh-gates-quoted-curl.sh test-merge-push-route-zsh-gates-quoted-push.sh test-merge-push-route-zsh-gates-untold.sh test-merge-push-route-gates.sh test-merge-push-route-gates-front.sh test-merge-push-route-gates-pipe.sh test-merge-push-route-gates-undone.sh test-merge-file-word-gates.sh test-gh-merge-gates.sh test-gh-merge-gates-files.sh test-gh-merge-gates-addresses.sh test-gh-merge-gates-pairs.sh test-gh-merge-gates-twos.sh test-gh-merge-gates-stdin.sh test-gh-merge-gates-copy.sh
lib/merge-first-words.sh|test-merge-push-route-zsh.sh test-merge-push-route-zsh-counts.sh test-merge-file-word.sh test-merge-file-word-cost.sh test-merge-file-word-untried.sh test-merge-file-word-zsh.sh test-merge-push-route-zsh-gates.sh test-merge-push-route-zsh-gates-push.sh test-merge-push-route-zsh-gates-words.sh test-merge-push-route-zsh-gates-quoted.sh test-merge-push-route-zsh-gates-quoted-curl.sh test-merge-push-route-zsh-gates-quoted-push.sh test-merge-push-route-zsh-gates-untold.sh test-merge-push-route-gates.sh test-merge-push-route-gates-front.sh test-merge-push-route-gates-pipe.sh test-merge-push-route-gates-undone.sh test-merge-file-word-gates.sh test-gh-merge-gates.sh test-gh-merge-gates-files.sh test-gh-merge-gates-addresses.sh test-gh-merge-gates-pairs.sh test-gh-merge-gates-twos.sh test-gh-merge-gates-stdin.sh test-gh-merge-gates-copy.sh
lib/script-run-words.sh|test-merge-push-route-zsh.sh test-merge-push-route-zsh-counts.sh test-merge-file-word.sh test-merge-file-word-cost.sh test-merge-file-word-untried.sh test-merge-file-word-zsh.sh test-merge-push-route-zsh-gates.sh test-merge-push-route-zsh-gates-push.sh test-merge-push-route-zsh-gates-words.sh test-merge-push-route-zsh-gates-quoted.sh test-merge-push-route-zsh-gates-quoted-curl.sh test-merge-push-route-zsh-gates-quoted-push.sh test-merge-push-route-zsh-gates-untold.sh test-merge-push-route-gates.sh test-merge-push-route-gates-front.sh test-merge-push-route-gates-pipe.sh test-merge-push-route-gates-undone.sh test-merge-file-word-gates.sh test-gh-merge-gates.sh test-gh-merge-gates-files.sh test-gh-merge-gates-addresses.sh test-gh-merge-gates-pairs.sh test-gh-merge-gates-twos.sh test-gh-merge-gates-stdin.sh test-gh-merge-gates-copy.sh
lib/merge-gates.sh|test-merge-push-route-zsh-gates.sh test-merge-push-route-zsh-gates-push.sh test-merge-push-route-zsh-gates-words.sh test-merge-push-route-zsh-gates-quoted.sh test-merge-push-route-zsh-gates-quoted-curl.sh test-merge-push-route-zsh-gates-quoted-push.sh test-merge-push-route-zsh-gates-untold.sh test-merge-push-route-gates.sh test-merge-push-route-gates-front.sh test-merge-push-route-gates-pipe.sh test-merge-push-route-gates-undone.sh test-merge-file-word-gates.sh test-gh-merge-gates.sh test-gh-merge-gates-files.sh test-gh-merge-gates-addresses.sh test-gh-merge-gates-pairs.sh test-gh-merge-gates-twos.sh test-gh-merge-gates-stdin.sh test-gh-merge-gates-copy.sh
lib/settings-file.sh|test-merge-push-route-zsh-gates.sh test-merge-push-route-zsh-gates-push.sh test-merge-push-route-zsh-gates-words.sh test-merge-push-route-zsh-gates-quoted.sh test-merge-push-route-zsh-gates-quoted-curl.sh test-merge-push-route-zsh-gates-quoted-push.sh test-merge-push-route-zsh-gates-untold.sh test-merge-push-route-gates.sh test-merge-push-route-gates-front.sh test-merge-push-route-gates-pipe.sh test-merge-push-route-gates-undone.sh test-merge-file-word-gates.sh test-gh-merge-gates.sh test-gh-merge-gates-files.sh test-gh-merge-gates-addresses.sh test-gh-merge-gates-pairs.sh test-gh-merge-gates-twos.sh test-gh-merge-gates-stdin.sh test-gh-merge-gates-copy.sh
zsh_builtin_gate.py|test-merge-push-route-zsh-counts.sh
lib/merge-file-word-harness.sh|test-merge-file-word.sh test-merge-file-word-cost.sh test-merge-file-word-untried.sh test-merge-file-word-zsh.sh test-merge-file-word-gates.sh
lib/gh-merge-gates-harness.sh|test-gh-merge-gates.sh test-gh-merge-gates-files.sh test-gh-merge-gates-addresses.sh test-gh-merge-gates-pairs.sh test-gh-merge-gates-twos.sh test-gh-merge-gates-stdin.sh test-gh-merge-gates-copy.sh
bin/gh|test-gh-merge-gates.sh test-gh-merge-gates-files.sh test-gh-merge-gates-addresses.sh test-gh-merge-gates-pairs.sh test-gh-merge-gates-twos.sh test-gh-merge-gates-stdin.sh test-gh-merge-gates-copy.sh
block-red-merge.sh|test-merge-push-route-zsh-gates-words.sh test-merge-push-route-zsh-gates-quoted.sh test-merge-push-route-zsh-gates-quoted-curl.sh test-merge-push-route-zsh-gates-quoted-push.sh test-merge-push-route-zsh-gates-untold.sh
pr-review-gate.sh|test-merge-script-route.sh
require-changelog-tag.sh|test-merge-push-route-gates-pipe.sh test-merge-push-route-gates-undone.sh test-merge-script-route.sh
lib/gh-stdin-words.txt|test-gh-merge-gates.sh test-gh-merge-gates-files.sh test-gh-merge-gates-addresses.sh test-gh-merge-gates-pairs.sh test-gh-merge-gates-twos.sh test-gh-merge-gates-stdin.sh test-gh-merge-gates-copy.sh
PAIRS

# 7. the merge helper reads its picking from this library, never a copy of its own
check "lib/merge-when-ready.sh sources this library" \
  "grep -q 'touched-suites.sh' '$DIR/lib/merge-when-ready.sh'"
check "and calls its picking" \
  "grep -q 'touched_suites_pick \"' '$DIR/lib/merge-when-ready.sh'"
check "and holds no copy of the key reading (ut_keys)" \
  "! grep -q '^ut_keys()' '$DIR/lib/merge-when-ready.sh'"

R5659="$WORK/real-5659"; mkdir -p "$R5659"; : > "$R5659/deleted"
( cd "$DIR" && find . -name __pycache__ -prune -o -type f -print | sed 's|^\./||' | LC_ALL=C sort ) > "$R5659/tree"
while IFS='|' read -r changed suites; do
  printf '%s\n' "$changed" > "$R5659/changed"
  printf '%s\n' $suites > "$R5659/paths"
  touched_suites_pick "$R5659" "$DIR" "this change"; rc=$?
  for s in $suites; do
    got="$(awk -F'\t' -v s="$s" -v why="names $changed" '$1 == s && $2 == why { print "chosen" }' "$R5659/chosen")"
    check "#5659 a change to $changed selects $s, which tests it through its harness" \
      "[ $rc -eq 0 ] && [ '$got' = chosen ]" "rc=$rc; chosen: $(tr '\t' ' ' < "$R5659/chosen")"
  done
done <<'PAIRS'
payload-write-gate.sh|test-payload-write-gate-text-forms.sh test-payload-write-gate-text-forms-copies.sh test-payload-write-gate-text-forms-copy-places.sh test-payload-write-gate-text-forms-sed.sh test-payload-write-gate-text-forms-between-and-table.sh
lib/payload-write-gate-text-forms-harness.sh|test-payload-write-gate-text-forms.sh test-payload-write-gate-text-forms-copies.sh test-payload-write-gate-text-forms-copy-places.sh test-payload-write-gate-text-forms-sed.sh test-payload-write-gate-text-forms-between-and-table.sh
PAIRS

echo ""
echo "PASS=$pass FAIL=$fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
