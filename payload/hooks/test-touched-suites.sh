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

. "$DIR/lib/settings-file.sh" 2>/dev/null || hook_settings_file() { return 1; }
. "$DIR/lib/touched-suites.sh" 2>/dev/null || true
. "$DIR/lib/merge-gates.sh" 2>/dev/null || true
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

Q="$WORK/reach"; mkdir -p "$Q/root/hooks/lib" "$Q/root/tests"; : > "$Q/deleted"
q_file(){ printf '%s\n' "$1" >> "$Q/tree"; { printf '#!/usr/bin/env bash\n'; cat; } > "$Q/root/$1"; }
q_suite(){ printf '%s\n' "$1" >> "$Q/paths"; { printf '. "$HERE/lib/all-load.sh" || {\n  echo "FAIL: lib/all-load.sh is missing"\n}\n'; cat; } | q_file "$1"; }
q_pick(){ printf '%s\n' "$1" > "$Q/changed"; touched_suites_pick "$Q" "$Q/root" "this pull"; q_rc=$?; }
q_said(){ awk -F'\t' -v s="$1" '$1 == s { print $2 }' "$Q/chosen"; }
q_check(){ check "$1" "[ $q_rc -eq 0 ] && [ \"\$(q_said '$2')\" = '$3' ]" "rc=$q_rc; $(cat "$Q/chosen")"; }
: > "$Q/tree"; : > "$Q/paths"
printf 'timer(){ bash "$LIB/timer.sh"; }\n. "${BASH_SOURCE[0]%%all-load.sh}./under.sh" 2>/dev/null || exit 1\n' | q_file hooks/lib/all-load.sh
printf '. "$HERE/lib/under-that.sh"\n. "$HERE/lib/under-gone.sh"\n' | q_file hooks/lib/under.sh
printf 'echo under that\n' | q_file hooks/lib/under-that.sh
printf 'echo gated\n' | q_file hooks/gated.sh
printf 'echo timer\n' | q_file hooks/lib/timer.sh
printf 'echo tool\n' | q_file tool
printf 'HOOK="$HERE/gated.sh"\n. "$HERE/lib/deep.sh"\n' | q_file hooks/lib/harness.sh
printf 'echo deep\n' | q_file hooks/lib/deep.sh
printf '# bash "$HERE/gated.sh" is what this helps with\nsay(){ echo "gated.sh, lib/gated.sh and hooks/gated.sh are named here"; }\n' | q_file hooks/lib/notes.sh
printf '. "$HERE/lib/harness.sh"\n' | q_suite hooks/test-harness.sh
printf 'H="$HERE/lib/harness.sh"\nsource "$H"\n' | q_suite hooks/test-by-variable.sh
printf '. "${BASH_SOURCE[0]%%strip.sh}./harness.sh" 2>/dev/null || {\n  echo "strip.sh"\n}\n' | q_file hooks/lib/strip.sh
printf '. "$HERE/lib/strip.sh"\n' | q_suite hooks/test-by-strip.sh
printf 'load(){\n  local said="" lib="${BASH_SOURCE[0]%%second.sh}./harness.sh"\n  . "$lib" || echo "gone.sh"\n}\n' | q_file hooks/lib/second.sh
printf '. "$HERE/lib/second.sh"\n' | q_suite hooks/test-by-second.sh
printf 'L="$HERE/lib/harness.sh"\nout="$(bash -c \047. "$1"; . "$2" && say\047 _ "$HERE/lib/notes.sh" "$L")"\n' | q_suite hooks/test-by-argument.sh
printf 'bash -c \047. "$1" && say "it stands"\047 _ "$HERE/lib/harness.sh" "$HERE/lib/notes.sh"\n' | q_suite hooks/test-by-first-argument.sh
printf 'out="$(bash -c \047. "$1" && say\047 _ "$HERE/lib/notes.sh" "$HERE/lib/harness.sh")"\n' | q_suite hooks/test-unsourced-argument.sh
printf 'cat > "$BIN/tool" <<\047EOS\047\n. "$HANDED"\nEOS\nHANDED="$HERE/lib/harness.sh" bash "$BIN/tool"\n' | q_suite hooks/test-by-later-variable.sh
printf '. "$(cd "$(dirname "$HERE/notes.sh")" && pwd)/lib/har""ness.sh"\n' | q_suite hooks/test-by-folder.sh
printf 'for l in notes harness; do\n  . "$HERE/lib/$l.sh"\ndone\n' | q_suite hooks/test-by-loop.sh
printf '# . "$HERE/lib/harness.sh"\necho "lib/harness.sh is not loaded here"\n' | q_suite hooks/test-comment.sh
printf '. "$HERE/lib/notes.sh"\n' | q_suite hooks/test-notes.sh
printf 'bash "$ROOT/tool" send\n' | q_suite tests/test-tool.sh
printf 'SUITE_PART=2 exec bash "$here/test-tool.sh"\n' | q_suite tests/test-tool-part2.sh
printf 'echo "bash test-tool.sh"\n' | q_suite tests/test-tool-said.sh
printf 'for f in claude other/tool; do\n  run "bash $REPO/$f"\ndone\n' | q_suite hooks/test-tool-by-loop.sh
printf 'bash "$HERE/lib/all-load.sh" 5\n' | q_suite hooks/test-all-load.sh
printf 'bash -c \047. "$1"; timer\047 _ "$HERE/lib/all-load.sh"\n' | q_suite hooks/test-all-load-handed.sh
: > "$Q/root/other"

q_pick hooks/gated.sh
q_check "#5690 a suite that drives a changed hook through a library it sources is chosen, naming both" \
  hooks/test-harness.sh "reaches hooks/gated.sh through hooks/lib/harness.sh"
q_check "#5690 and one that sources the library by a variable" hooks/test-by-variable.sh "reaches hooks/gated.sh through hooks/lib/harness.sh"
q_check "#5690 and one that sources it from a list" hooks/test-by-loop.sh "reaches hooks/gated.sh through hooks/lib/harness.sh"
q_check "#5690 and one whose library strips its own name off its path to source it" hooks/test-by-strip.sh "reaches hooks/gated.sh through hooks/lib/strip.sh"
q_check "#5690 and one whose library sources it by the second variable a line sets" hooks/test-by-second.sh "reaches hooks/gated.sh through hooks/lib/second.sh"
q_check "#5690 and one that sources it from a folder worked out from another script's name" hooks/test-by-folder.sh "reaches hooks/gated.sh through hooks/lib/harness.sh"
q_check "#5690 and one that sources it in a script it hands the path to" hooks/test-by-argument.sh "reaches hooks/gated.sh through hooks/lib/harness.sh"
q_check "#5690 and one whose handed script opens by sourcing it" hooks/test-by-first-argument.sh "reaches hooks/gated.sh through hooks/lib/harness.sh"
q_check "#5690 but not one whose script is handed it and sources another" hooks/test-unsourced-argument.sh ""
q_check "#5690 and one that sets the variable after the line that sources it" hooks/test-by-later-variable.sh "reaches hooks/gated.sh through hooks/lib/harness.sh"
q_check "#5690 a suite that only names the library in a comment and a message is not" hooks/test-comment.sh ""
q_check "#5690 nor one whose library only names the hook in a comment and a message" hooks/test-notes.sh ""
q_pick hooks/lib/deep.sh
q_check "#5690 a library sourced by a library a suite sources chooses the suite" hooks/test-harness.sh "reaches hooks/lib/deep.sh through hooks/lib/harness.sh"
q_pick hooks/lib/harness.sh
q_check "#5690 a library named outright is still said to be named" hooks/test-harness.sh "names hooks/lib/harness.sh"
q_pick tool
q_check "#5690 control: the suite that runs the tool names it" tests/test-tool.sh "names tool"
q_check "#5690 a suite that becomes that suite with exec is chosen" tests/test-tool-part2.sh "reaches tool through tests/test-tool.sh"
q_check "#5690 one that only says that suite's name is not" tests/test-tool-said.sh ""
q_check "#5690 a path built from a list that holds the file is a mention of it" hooks/test-tool-by-loop.sh "names tool"
q_pick hooks/lib/timer.sh
check "#5690 what a library every suite loads runs chooses no suite" "[ $q_rc -eq 0 ] && [ ! -s '$Q/chosen' ]" "$(cat "$Q/chosen")"
q_pick hooks/lib/under-that.sh
check "#5690 nor does what that library sources, which is listed beside it instead, with what that sources" \
  "[ $q_rc -eq 0 ] && [ ! -s '$Q/chosen' ] && [ \"\$(LC_ALL=C sort '$Q/everywhere.sources' | tr '\n' ' ')\" = 'hooks/lib/under-that.sh hooks/lib/under.sh ' ]" "$(cat "$Q/chosen" "$Q/everywhere.sources" 2>&1)"
{ cat "$Q/tree"; echo hooks/lib/under-gone.sh; } > "$Q/tree.base"; echo hooks/lib/under-gone.sh > "$Q/deleted"
q_pick hooks/lib/under-that.sh
check "#5690 a file the change deletes and a library there still sources is listed too" \
  "[ $q_rc -eq 0 ] && [ ! -s '$Q/chosen' ] && grep -qx hooks/lib/under-gone.sh '$Q/everywhere.sources'" "$(cat "$Q/chosen" "$Q/everywhere.sources" 2>&1)"
: > "$Q/deleted"
q_pick hooks/lib/all-load.sh
check "#5690 and a change to that library chooses only the suites that test it, by running it or in a script handed its path" \
  "[ $q_rc -eq 0 ] && [ \"\$(cut -f1 '$Q/chosen' | tr '\n' ' ')\" = 'hooks/test-all-load-handed.sh hooks/test-all-load.sh ' ]" "$(cat "$Q/chosen")"
printf 'hooks/test-harness.sh\n' > "$Q/paths"
q_pick hooks/lib/timer.sh
check "#5690 which library every suite loads is told from every suite there is, not the ones asked about" \
  "[ $q_rc -eq 0 ] && [ ! -s '$Q/chosen' ] && grep -qx hooks/lib/all-load.sh '$Q/everywhere'" "$(cat "$Q/chosen" "$Q/everywhere")"
q_pick hooks/lib/deep.sh
q_check "#5690 and a suite asked about alone is still followed" hooks/test-harness.sh "reaches hooks/lib/deep.sh through hooks/lib/harness.sh"
check "#5690 every library it followed could be read" "[ ! -s '$Q/unread' ]" "$(cat "$Q/unread")"
mv "$Q/root/hooks/lib/harness.sh" "$Q/harness.kept"
q_pick hooks/lib/deep.sh
check "#5690 a library that could not be read is listed with the suite that sources it" \
  "[ $q_rc -eq 0 ] && grep -qxF \"\$(printf 'hooks/test-harness.sh\thooks/lib/harness.sh')\" '$Q/unread'" "$(cat "$Q/unread")"
check "#5661 and is given as one whose reach is not known, the pick having left it out" \
  "[ \"\$(touched_suites_unsure '$Q')\" = \"\$(printf 'hooks/test-harness.sh\thooks/lib/harness.sh')\" ]" "$(touched_suites_unsure "$Q" 2>&1)"
q_pick hooks/test-harness.sh
check "#5661 but not once the pick chose it for another reason" \
  "[ $q_rc -eq 0 ] && [ -s '$Q/chosen' ] && [ -s '$Q/unread' ] && unsure=\"\$(touched_suites_unsure '$Q')\" && [ -z \"\$unsure\" ]" "$(touched_suites_unsure "$Q" 2>&1)"
mv "$Q/unread" "$Q/unread.kept"
unsure_out="$(touched_suites_unsure "$Q" 2>/dev/null)"; unsure_rc=$?
check "#5661 and a list of unread libraries that is not there is an error, never none" "[ $unsure_rc -ne 0 ]" "rc=$unsure_rc, said '$unsure_out'"
mv "$Q/unread.kept" "$Q/unread"
mv "$Q/harness.kept" "$Q/root/hooks/lib/harness.sh"
mv "$Q/root/hooks/test-harness.sh" "$Q/suite.kept"
q_pick hooks/gated.sh
check "#5661 a suite asked about that could not be read returns 4, never a pick without it" "[ $q_rc -eq 4 ]" "rc=$q_rc; $(cat "$Q/chosen")"
printf 'hooks/test-by-loop.sh\n' > "$Q/paths"
q_pick hooks/gated.sh
q_check "#5661 control: one that could not be read and was not asked about stops no pick" hooks/test-by-loop.sh "reaches hooks/gated.sh through hooks/lib/harness.sh"
mv "$Q/suite.kept" "$Q/root/hooks/test-harness.sh"
printf 'bash "$HERE/lib/all-load.sh" 5\n' | q_suite tests/test-load.sh
printf 'SUITE_PART=2 exec bash "$here/test-load.sh"\n' | q_suite tests/test-load-part2.sh
printf 'tests/test-load-part2.sh\n' > "$Q/paths"
q_pick hooks/lib/all-load.sh
q_check "#5668 a part asked about alone is chosen when the suite file it becomes tests the library every suite loads" \
  tests/test-load-part2.sh "runs with tests/test-load.sh, a part of the same suite, which names hooks/lib/all-load.sh"

R="$WORK/real"; mkdir -p "$R"; : > "$R/deleted"
( cd "$DIR" && find . -name __pycache__ -prune -o -type f -print | sed 's|^\./||' | LC_ALL=C sort ) > "$R/tree"
grep -E '^test-[^/]*\.sh$' "$R/tree" > "$R/paths"
guarded="$(cd "$DIR" && grep -l '^gmg_world$' test-*.sh)"
check "#5662 the suites that send merges through the guard on gh are found" \
  "[ $(printf '%s\n' "$guarded" | grep -c .) -ge 7 ]" "$guarded"
SETTINGS="$(hook_settings_file "$DIR/..")"; settings_rc=$?
check "the settings that register the merge gates are beside the hooks, as settings.hooks.json or settings.json" "[ $settings_rc -eq 0 ]" "neither is in $DIR/.."
gates="$(mg_gate_files "$SETTINGS" "$DIR")"
check "#5690 the gates the guard on gh asks are read from the settings" "[ $(printf '%s\n' "$gates" | grep -c .) -ge 5 ]" "$gates"
asked="bin/gh lib/gh-merge-gates-harness.sh lib/merge-selector.py work_names_publish_gate.py $(printf '%s ' $gates)"
routed="$(cd "$DIR" && grep -lE '^[^#]*(^|[ ;&|{(])(\.|source) [^#]*merge-push-route-harness\.sh' test-*.sh)"
check "#5690 the suites that source the push route harness are found" "[ $(printf '%s\n' "$routed" | grep -c .) -ge 8 ]" "$routed"
{
  for f in $asked; do for s in $guarded; do printf '%s\t%s\n' "$s" "$f"; done; done
  for s in $routed; do printf '%s\tlib/merge-target.sh\n' "$s"; done
  printf 'test-suite-deadline.sh\tlib/suite-deadline.sh\n'
  while IFS='|' read -r lib suites; do
    for s in $suites; do printf '%s\t%s\n' "$s" "$lib"; done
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
block-red-merge.sh|test-merge-file-word-gates.sh test-merge-push-route-zsh-gates-push.sh test-merge-push-route-zsh-gates-words.sh test-merge-push-route-zsh-gates-quoted.sh test-merge-push-route-zsh-gates-quoted-curl.sh test-merge-push-route-zsh-gates-quoted-push.sh test-merge-push-route-zsh-gates-untold.sh test-merge-push-route-zsh-gates.sh test-merge-push-route-gates.sh test-merge-push-route-gates-front.sh test-merge-push-route-gates-pipe.sh test-merge-push-route-gates-undone.sh test-merge-script-route.sh test-merge-script-route-lost.sh
pr-review-gate.sh|test-merge-script-route.sh test-merge-script-route-lost.sh
require-changelog-tag.sh|test-merge-push-route-gates.sh test-merge-script-route.sh test-merge-script-route-lost.sh
lib/gh-stdin-words.txt|test-gh-merge-gates.sh test-gh-merge-gates-files.sh test-gh-merge-gates-addresses.sh test-gh-merge-gates-pairs.sh test-gh-merge-gates-twos.sh test-gh-merge-gates-stdin.sh test-gh-merge-gates-copy.sh
block-red-merge.sh|test-block-red-merge.sh test-block-red-merge-reads.sh test-block-red-merge-override.sh
lib/block-red-merge-harness.sh|test-block-red-merge.sh test-block-red-merge-reads.sh test-block-red-merge-override.sh
lib/merge-target.sh|test-block-red-merge.sh test-block-red-merge-reads.sh test-block-red-merge-override.sh
lib/merge-caller.sh|test-block-red-merge.sh test-block-red-merge-reads.sh test-block-red-merge-override.sh
lib/bounded-run.sh|test-block-red-merge.sh test-block-red-merge-reads.sh test-block-red-merge-override.sh
lib/merge-read.sh|test-block-red-merge.sh test-block-red-merge-reads.sh test-block-red-merge-override.sh
lib/whole-number.sh|test-block-red-merge.sh test-block-red-merge-reads.sh test-block-red-merge-override.sh
payload-write-gate.sh|test-payload-write-gate-text-forms.sh test-payload-write-gate-text-forms-copies.sh test-payload-write-gate-text-forms-copy-places.sh test-payload-write-gate-text-forms-sed.sh test-payload-write-gate-text-forms-between-and-table.sh
lib/payload-write-gate-text-forms-harness.sh|test-payload-write-gate-text-forms.sh test-payload-write-gate-text-forms-copies.sh test-payload-write-gate-text-forms-copy-places.sh test-payload-write-gate-text-forms-sed.sh test-payload-write-gate-text-forms-between-and-table.sh
lib/pr-opening-check-harness.sh|test-pr-opening-check.sh test-pr-opening-check-failing.sh test-pr-opening-check-ci.sh test-pr-opening-check-ci-follow.sh test-pr-opening-check-hold.sh test-pr-opening-check-line.sh
lib/pr-opening-check.sh|test-pr-opening-check.sh test-pr-opening-check-failing.sh test-pr-opening-check-ci.sh test-pr-opening-check-ci-follow.sh test-pr-opening-check-hold.sh test-pr-opening-check-line.sh
lib/ci-direct-checks.py|test-pr-opening-check.sh test-pr-opening-check-failing.sh test-pr-opening-check-ci.sh test-pr-opening-check-ci-follow.sh test-pr-opening-check-hold.sh test-pr-opening-check-line.sh
PAIRS
} | LC_ALL=C sort -u > "$R/want"
cut -f2 "$R/want" | LC_ALL=C sort -u > "$R/changed"
touched_suites_pick "$R" "$DIR" "this change"; rc=$?
check "#5690 every suite here is read against every one of those files in one pass" "[ $rc -eq 0 ] && [ -s '$R/pairs' ]" "rc=$rc"
LC_ALL=C sort -u "$R/pairs" > "$R/got"
while read -r f; do
  missed="$(awk -F'\t' -v f="$f" '$2 == f { print $1 }' "$R/want" | LC_ALL=C comm -23 - <(awk -F'\t' -v f="$f" '$2 == f { print $1 }' "$R/got") | tr '\n' ' ')"
  check "#5662 #5659 #5690 a change to $f chooses every suite known to test it" "[ -z '$missed' ]" "not chosen: $missed"
done < "$R/changed"
check "#5690 the library every suite loads is found, and only it" "[ \"\$(cat '$R/everywhere')\" = lib/suite-deadline.sh ]" "$(cat "$R/everywhere")"
for f in lib/suite-isolation.sh lib/whole-number.sh lib/load-average.sh lib/recorded-pid.sh; do
  check "#5690 $f, which it sources, is listed beside it" "grep -qx '$f' '$R/everywhere.sources'" "$(cat "$R/everywhere.sources" 2>&1)"
done
n="$(awk -F'\t' '$2 == "lib/suite-deadline.sh"' "$R/got" | grep -c .)"
check "#5690 and a change to it chooses only the few suites that run it" "[ '$n' -le 40 ]" "$n chosen"
check "#5690 every library a suite sources here could be read" "[ ! -s '$R/unread' ]" "$(cat "$R/unread")"

ROOT5690="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
if [ -n "$ROOT5690" ] && [ -f "$ROOT5690/claude-sync" ]; then
  A="$WORK/tree-5690"; mkdir -p "$A"; : > "$A/deleted"
  git -C "$ROOT5690" ls-files > "$A/tree"
  { grep -E '^tests/test-[^/]*\.sh$' "$A/tree"; echo payload/hooks/test-slack-drafts-only-gate-tools-cache.sh; } > "$A/paths"
  echo claude-sync > "$A/changed"
  touched_suites_pick "$A" "$ROOT5690" "this change"; rc=$?
  sync_parts="$(cd "$ROOT5690" && grep -lE '^[^#]*exec bash [^#]*/test-claude-sync\.sh' tests/test-*.sh)"
  n="$(printf '%s\n' "$sync_parts" | grep -c .)"
  check "#5690 the suites that become claude-sync's own suite are found" "[ '$n' -ge 16 ]" "$n found"
  missed="$(printf '%s\n' payload/hooks/test-slack-drafts-only-gate-tools-cache.sh "$sync_parts" | LC_ALL=C sort -u | LC_ALL=C comm -23 - <(cut -f1 "$A/chosen") | tr '\n' ' ')"
  check "#5690 a change to claude-sync chooses every part of its suite, and the suite that builds its path from a list" \
    "[ $rc -eq 0 ] && [ -z '$missed' ]" "rc=$rc; not chosen: $missed"
  echo tests/test-claude-sync-part5.sh > "$A/changed"
  touched_suites_pick "$A" "$ROOT5690" "this change"; rc=$?
  missed="$(printf 'tests/test-claude-sync.sh\n%s\n' "$sync_parts" | LC_ALL=C sort -u | LC_ALL=C comm -23 - <(cut -f1 "$A/chosen") | tr '\n' ' ')"
  check "#5668 a change to one part of claude-sync's own suite chooses the suite file and every other part" \
    "[ $rc -eq 0 ] && [ -z '$missed' ]" "rc=$rc; not chosen: $missed"
else
  echo "SUITE-PART-UNMEASURED #5690: these hooks sit in no checkout that holds claude-sync, so which suites a change to it chooses was not asked"
fi

says_it_tests() {
  local least="$1" libs="$2" n=0 suite line lib lacks=""; shift 2
  for suite in "$@"; do
    n=$((n + 1)); line=" $(sed -n '/^# send-gate: scans /{s///p;q;}' "$DIR/$suite" 2>/dev/null) "
    for lib in $libs; do case "$line" in *" hooks/lib/$lib "*) ;; *) lacks="$lacks $suite:$lib" ;; esac; done
  done
  check "#5663 every piece of a split suite says which library it tests ($libs), so a send that changes one runs them all" \
    "[ $n -ge $least ] && [ -z '$lacks' ]" "$n suites read, $least wanted; not said:$lacks"
}
pieces_of() { (cd "$DIR" && grep -lF "$1" test-*.sh | grep -v '^test-touched-suites\.sh$'); }
says_it_tests 7 "ai-review-run.py ar-review-diff.sh review-answered.py" $(pieces_of '. "$DIR/lib/pr-review-harness.sh"')
says_it_tests 6 "pr-opening-check.sh ci-direct-checks.py ai-review-common.sh merge-ahead.sh" $(pieces_of '. "$DIR/lib/pr-opening-check-harness.sh"')
says_it_tests 5 "py-file-runs.py" $(cd "$DIR" && ls test-slack-drafts-python-file-runs*.sh)
says_it_tests 4 "program-writes.py written-paths.py" test-slack-drafts-only-gate-{data-files,sourced-paths,written-files,program-writes}.sh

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
  "has tests/test-big-part2.sh 'reaches hooks/lib/a.sh through tests/test-big.sh'" "$(cat "$Q/chosen" 2>&1)"
check "#5668 and its part 3" \
  "has tests/test-big-part3.sh 'reaches hooks/lib/a.sh through tests/test-big.sh'" "$(cat "$Q/chosen" 2>&1)"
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
  "[ $rc -eq 0 ] && has tests/test-big-part3.sh 'reaches hooks/lib/a.sh through tests/test-big.sh'" "rc=$rc
$(cat "$Q/chosen" 2>&1)"
check "#5668 and nothing that was not offered is chosen" "[ \"\$(grep -c . '$Q/chosen')\" = 1 ]" "$(cat "$Q/chosen" 2>&1)"
parts_pick hooks/lib/z.sh
check "#5668 a library its suite file loads that cannot be read is said of the part offered, never of the suite file, which was not" \
  "[ \"\$(touched_suites_unsure '$Q' 2>&1)\" = \"\$(line tests/test-big-part3.sh hooks/lib/a.sh)\" ]" "$(touched_suites_unsure "$Q" 2>&1)"
parts_pick tests/test-big-part2.sh
check "#5668 a part offered alone is chosen when another part of its suite changed" \
  "has tests/test-big-part3.sh 'runs with tests/test-big-part2.sh, a part of the same suite, which is changed by this pull'" "$(cat "$Q/chosen" 2>&1)"
check "#5668 for a part offered without its suite file, the suite file is listed as one the pick reads beside it" \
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
  "grep -qxF -- \"\$(line tests/test-big-part2.sh 'reaches hooks/lib/a.sh through tests/test-big.sh')\" '$K/chosen'" "$(cat "$K/chosen" 2>&1)"
check "#5668 and the fetched records are as they were" \
  "[ \"\$(cat '$K/parts/part-unmeasured-1/unmeasured.tsv' 2>&1)\" = \"\$(printf 'test-big-part2.sh\tno Chrome')\" ]" "$(ls -l "$K/parts" 2>&1)"
check "#5668 every working file the pick adds to a caller's folder past the ones it had before parts is named pick.<something>, so it takes no name a caller uses" \
  "[ -z \"\$(ls '$K' | grep -v -x -E 'tree|paths|changed|deleted|root|parts|keys|cannot|chosen|scan|absent|unread|everywhere|everywhere\\.sources|pairs|read|facts|picked|pick\\..*')\" ]" "$(ls "$K" 2>&1)"

echo ""
echo "PASS=$pass FAIL=$fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
