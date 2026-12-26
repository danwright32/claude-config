#!/usr/bin/env bash
# Tests for lib/touched-suites.sh, the one reading of which suites a change touches (claude-config#4432).
#
# The merge helper picks the suites the checks left untested that a pull request touches (#3312), and
# claude-sync's receive picks the installed suites the files a pull wrote touch. Both read the same
# rule from this library, so the two can never decide differently about one change (L370).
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

# 7. the merge helper reads its picking from this library, never a copy of its own
check "lib/merge-when-ready.sh sources this library" \
  "grep -q 'touched-suites.sh' '$DIR/lib/merge-when-ready.sh'"
check "and calls its picking" \
  "grep -q 'touched_suites_pick \"' '$DIR/lib/merge-when-ready.sh'"
check "and holds no copy of the key reading (ut_keys)" \
  "! grep -q '^ut_keys()' '$DIR/lib/merge-when-ready.sh'"

Q="$WORK/parts"; mkdir -p "$Q/root/hooks/lib" "$Q/root/tests"
printf '%s\n' hooks/lib/a.sh hooks/lib/z.sh tests/test-big.sh tests/test-big-part2.sh tests/test-big-part3.sh \
  tests/test-solo-part2.sh tests/test-shared-parts.sh tests/test-plain.sh > "$Q/tree"
printf '#!/usr/bin/env bash\ncase "${SUITE_PART:-1}" in 2) . "$HERE/../hooks/lib/a.sh" ;; esac\n' > "$Q/root/tests/test-big.sh"
for n in 2 3; do printf '#!/usr/bin/env bash\nSUITE_PART=%s exec bash "$HERE/test-big.sh"\n' "$n" > "$Q/root/tests/test-big-part$n.sh"; done
printf '#!/usr/bin/env bash\necho solo\n' > "$Q/root/tests/test-solo-part2.sh"
printf '#!/usr/bin/env bash\necho shared\n' > "$Q/root/tests/test-shared-parts.sh"
printf '#!/usr/bin/env bash\necho plain\n' > "$Q/root/tests/test-plain.sh"
parts_paths(){ printf '%s\n' "$@" > "$Q/paths"; }
parts_pick(){ printf '%s\n' "$@" > "$Q/changed"; : > "$Q/deleted"; touched_suites_pick "$Q" "$Q/root" "this pull" 2>/dev/null; }
line(){ printf '%s\t%s' "$1" "$2"; }
has(){ grep -qxF -- "$(line "$1" "$2")" "$Q/chosen"; }

parts_paths tests/test-big.sh tests/test-big-part2.sh tests/test-big-part3.sh tests/test-solo-part2.sh tests/test-shared-parts.sh tests/test-plain.sh
parts_pick hooks/lib/a.sh; rc=$?
check "#5668 a pick over a suite run in parts succeeds" "[ $rc -eq 0 ]" "rc=$rc"
check "#5668 the suite file naming the changed file is chosen for naming it" \
  "has tests/test-big.sh 'names hooks/lib/a.sh'" "$(cat "$Q/chosen" 2>&1)"
check "#5668 and its part 2, whose own file names nothing changed, is chosen with it" \
  "has tests/test-big-part2.sh 'runs with tests/test-big.sh, a part of the same suite, which names hooks/lib/a.sh'" "$(cat "$Q/chosen" 2>&1)"
check "#5668 and its part 3" \
  "has tests/test-big-part3.sh 'runs with tests/test-big.sh, a part of the same suite, which names hooks/lib/a.sh'" "$(cat "$Q/chosen" 2>&1)"
check "#5668 a file named like a part with no suite file beside it is not one" "! grep -q '^tests/test-solo-part2.sh' '$Q/chosen'" "$(cat "$Q/chosen" 2>&1)"
check "#5668 nor a suite whose name only holds the word parts" "! grep -q '^tests/test-shared-parts.sh' '$Q/chosen'" "$(cat "$Q/chosen" 2>&1)"
check "#5668 three suites are chosen in all, each once" "[ \"\$(grep -c . '$Q/chosen')\" = 3 ] && [ \"\$(cut -f1 '$Q/chosen' | sort -u | grep -c .)\" = 3 ]" "$(cat "$Q/chosen" 2>&1)"

parts_pick tests/test-big-part3.sh
check "#5668 a changed part is chosen as changed" "has tests/test-big-part3.sh 'changed by this pull'" "$(cat "$Q/chosen" 2>&1)"
check "#5668 and the suite file it runs is chosen with it" \
  "has tests/test-big.sh 'runs with tests/test-big-part3.sh, a part of the same suite, which is changed by this pull'" "$(cat "$Q/chosen" 2>&1)"
check "#5668 and the suite's other part" \
  "has tests/test-big-part2.sh 'runs with tests/test-big-part3.sh, a part of the same suite, which is changed by this pull'" "$(cat "$Q/chosen" 2>&1)"

parts_pick hooks/lib/z.sh
check "#5668 a change no part of the suite names or is chooses none of it" "[ ! -s '$Q/chosen' ]" "$(cat "$Q/chosen" 2>&1)"

parts_paths tests/test-big-part3.sh tests/test-plain.sh
parts_pick hooks/lib/a.sh; rc=$?
check "#5668 a part offered without its suite file is still judged by the suite file it runs" \
  "[ $rc -eq 0 ] && has tests/test-big-part3.sh 'runs with tests/test-big.sh, a part of the same suite, which names hooks/lib/a.sh'" "rc=$rc
$(cat "$Q/chosen" 2>&1)"
check "#5668 and nothing that was not offered is chosen" "[ \"\$(grep -c . '$Q/chosen')\" = 1 ]" "$(cat "$Q/chosen" 2>&1)"
parts_pick tests/test-big-part2.sh
check "#5668 a part offered alone is chosen when another part of its suite changed" \
  "has tests/test-big-part3.sh 'runs with tests/test-big-part2.sh, a part of the same suite, which is changed by this pull'" "$(cat "$Q/chosen" 2>&1)"
check "#5668 the files the pick reads beside the suites offered are listed for a caller that must fetch them" \
  "[ \"\$(touched_suites_beside '$Q/tree' '$Q/paths' 2>&1)\" = tests/test-big.sh ]" "$(touched_suites_beside "$Q/tree" "$Q/paths" 2>&1)"
mv "$Q/root/tests/test-big.sh" "$Q/root/tests/test-big.sh.kept"
parts_pick hooks/lib/a.sh; rc=$?
check "#5668 a part whose suite file cannot be read returns 4, never a pick made without it" "[ $rc -eq 4 ]" "rc=$rc
$(cat "$Q/chosen" 2>&1)"
mv "$Q/root/tests/test-big.sh.kept" "$Q/root/tests/test-big.sh"

parts_paths tests/test-big.sh tests/test-big-part2.sh tests/test-big-part3.sh tests/test-solo-part2.sh tests/test-plain.sh
check "#5668 each part is listed with its suite and its number" \
  "[ \"\$(touched_suites_parts '$Q/tree' '$Q/paths' 2>&1)\" = \"\$(printf 'tests/test-big.sh\ttests/test-big.sh\t1\ntests/test-big-part2.sh\ttests/test-big.sh\t2\ntests/test-big-part3.sh\ttests/test-big.sh\t3')\" ]" \
  "$(touched_suites_parts "$Q/tree" "$Q/paths" 2>&1)"

cp "$Q/tree" "$Q/tree.base"; grep -vxF tests/test-big-part3.sh "$Q/tree.base" > "$Q/tree"
mv "$Q/root/tests/test-big-part3.sh" "$Q/root/tests/test-big-part3.sh.kept"
parts_paths tests/test-big.sh tests/test-big-part2.sh tests/test-plain.sh
: > "$Q/changed"; printf '%s\n' tests/test-big-part3.sh > "$Q/deleted"
touched_suites_pick "$Q" "$Q/root" "this pull" 2>/dev/null; rc=$?
check "#5668 a pick over a suite one part of which was deleted succeeds" "[ $rc -eq 0 ]" "rc=$rc"
check "#5668 a deleted part chooses the suite file it ran" \
  "has tests/test-big.sh 'runs with tests/test-big-part3.sh, a part of the same suite, which is deleted by this pull'" "$(cat "$Q/chosen" 2>&1)"
check "#5668 and the parts that remain" \
  "has tests/test-big-part2.sh 'runs with tests/test-big-part3.sh, a part of the same suite, which is deleted by this pull'" "$(cat "$Q/chosen" 2>&1)"
check "#5668 and nothing else" "[ \"\$(grep -c . '$Q/chosen')\" = 2 ]" "$(cat "$Q/chosen" 2>&1)"
grep -vxF tests/test-big-part2.sh "$Q/tree" > "$Q/tree.one"; mv "$Q/tree.one" "$Q/tree"
parts_paths tests/test-big.sh tests/test-plain.sh
printf '%s\n' tests/test-big-part2.sh tests/test-big-part3.sh > "$Q/deleted"
touched_suites_pick "$Q" "$Q/root" "this pull" 2>/dev/null
check "#5668 a suite whose every other part was deleted is still chosen for them" \
  "has tests/test-big.sh 'runs with tests/test-big-part2.sh, a part of the same suite, which is deleted by this pull'" "$(cat "$Q/chosen" 2>&1)"
printf '%s\n' hooks/lib/z.sh > "$Q/deleted"
touched_suites_pick "$Q" "$Q/root" "this pull" 2>/dev/null
check "#5668 a deleted file that is no part of any suite chooses none of it" "[ ! -s '$Q/chosen' ]" "$(cat "$Q/chosen" 2>&1)"

K="$WORK/helper"; mkdir -p "$K/parts/part-unmeasured-1" "$K/root/hooks/lib" "$K/root/tests"
printf 'test-big-part2.sh\tno Chrome\n' > "$K/parts/part-unmeasured-1/unmeasured.tsv"
printf '%s\n' hooks/lib/a.sh tests/test-big.sh tests/test-big-part2.sh > "$K/tree"
printf '#!/usr/bin/env bash\ncase "${SUITE_PART:-1}" in 2) . "$HERE/../hooks/lib/a.sh" ;; esac\n' > "$K/root/tests/test-big.sh"
printf '#!/usr/bin/env bash\nSUITE_PART=2 exec bash "$HERE/test-big.sh"\n' > "$K/root/tests/test-big-part2.sh"
printf '%s\n' tests/test-big-part2.sh > "$K/paths"; printf '%s\n' hooks/lib/a.sh > "$K/changed"; : > "$K/deleted"
said="$(touched_suites_pick "$K" "$K/root" "this pull request" 2>&1)"; rc=$?
check "#5668 a pick in the merge helper's folder, which holds the fetched records in a folder named parts, succeeds" "[ $rc -eq 0 ]" "rc=$rc
$said"
check "#5668 and chooses the untested part by the suite file it runs" \
  "grep -qxF -- \"\$(line tests/test-big-part2.sh 'runs with tests/test-big.sh, a part of the same suite, which names hooks/lib/a.sh')\" '$K/chosen'" "$(cat "$K/chosen" 2>&1)"
check "#5668 and the fetched records are as they were" \
  "[ \"\$(cat '$K/parts/part-unmeasured-1/unmeasured.tsv' 2>&1)\" = \"\$(printf 'test-big-part2.sh\tno Chrome')\" ]" "$(ls -l "$K/parts" 2>&1)"
check "#5668 every working file the pick adds to a caller's folder is named pick.<something>, so it takes no name a caller uses" \
  "[ -z \"\$(ls '$K' | grep -v -x -E 'tree|paths|changed|deleted|root|parts|keys|cannot|chosen|scan|pick\\..*')\" ]" "$(ls "$K" 2>&1)"

echo ""
echo "PASS=$pass FAIL=$fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
