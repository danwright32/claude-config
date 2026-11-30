#!/usr/bin/env bash
# Tests for how the payload write gate walks a list it holds in a variable (claude-config#3872).
#
# The gate walks its lists in the shell, with no here document, because a loop fed through one is
# skipped whole where bash cannot make the here document's temporary file. The plain way to do
# that, cutting the first line off the whole of what is left, makes bash read all of it again for
# every line: measured on 2026-11-30 on bash 3.2.57, a list of 2,000 names took most of a minute
# to walk where a loop that reads it took a tenth of a second, and the check after a call, which
# has ten seconds, ran out of them on a call that changed 500 files. So the gate cuts lines off a
# small block (list_from, list_next).
#
# Three things are held here: that every list the gate walks whole goes through list_next, that
# list_next hands back each line as it stands, and what it costs. The cost is a ratio against a
# loop that reads the same list from a file, both timed here three times in turn with the least
# of each taken, so a busy machine slows both alike and no limit in seconds is leaned on.
#
# What the gate DECIDES in a folder with room for small files only is held by the staged rows of
# test-payload-write-gate.sh, which need that suite's checkouts and watcher.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/payload-write-gate.sh"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

# Two rows walk their lists in a UTF-8 locale, where bash counts a list in characters, a letter of
# two bytes is one of them, and the cut costs most. The locale is one this machine has: a name it
# lacks falls back to C, where those rows would pass without having counted a character.
. "$DIR/lib/test_bad_byte_locale.sh" || {
  echo "FAIL: $(basename "$0"): lib/test_bad_byte_locale.sh is missing, so the rows that walk a list in a UTF-8 locale have no locale to run under."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
WALK_UTF8=yes
WALK_LOCALE="$(bad_byte_locale)" || WALK_UTF8=no
if [ "$WALK_UTF8" = no ]; then
  echo "SUITE-PART-UNMEASURED #3872 the write gate's walk of a list in a UTF-8 locale (two rows: every line of 300 as it stands, and the cost of 2,000 lines): this machine lists none of the UTF-8 locales lib/test_bad_byte_locale.sh looks for, so the walk would count bytes here, never characters"
fi
check_utf8() { if [ "$WALK_UTF8" = yes ]; then check "$@"; fi; }

if [ ! -f "$HOOK" ]; then
  echo "test-payload-write-gate-list-walk: there is no payload-write-gate.sh beside this suite at $DIR." >&2
  printf 'SUITE-NOT-RUN %s\n' "needs payload-write-gate.sh beside it"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
fi

FIX="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/payload-write-gate-walk.XXXXXXXX")" && pwd -P)"
trap 'rm -rf "$FIX"' EXIT

echo "payload write gate: every list it walks whole goes through one walk (claude-config#3872)"
# The two functions are taken from the gate's own file, so what is timed and compared below is
# what the gate runs. A bash started with BASH_ENV naming that file has them before its first
# command.
sed -n '/^list_from(){/,/^}/p; /^list_next(){/,/^}/p' "$HOOK" > "$FIX/list-fns.sh"
found="$(grep -c -E '^list_(from|next)\(\)\{' "$FIX/list-fns.sh")"
[ "$found" = 2 ] \
  && check "#3872 payload-write-gate.sh holds list_from and list_next, once each" ok \
  || check "#3872 payload-write-gate.sh holds list_from and list_next, once each" "$found of the two were found at the start of a line in payload-write-gate.sh, so nothing below walked a list with the gate's own walk"
# A first line cut off a WHOLE list is the costly form. It stands twice: inside list_next, where
# the list is a block, and in the loop over the checkouts a call was noted for, whose list is one
# line a checkout and which runs inside another walk.
walks="$(grep -c 'while list_next; do' "$HOOK")"
cuts="$(grep -c -F "%%\$'\\n'*}" "$HOOK")"
[ "$walks" = 4 ] && [ "$cuts" = 2 ] \
  && check "#3872 the four lists the gate walks whole are walked by list_next, and a first line is cut off a list nowhere but in list_next and in the loop over a call's checkouts" ok \
  || check "#3872 the four lists the gate walks whole are walked by list_next, and a first line is cut off a list nowhere but in list_next and in the loop over a call's checkouts" "$walks loops walk by list_next where there were 4, and a first line is cut off a list in $cuts places where there were 2: a loop that cuts each line off the whole list reads the whole list again for every line"
feeds="$(grep -c 'done <<' "$HOOK")"
[ "$feeds" = 0 ] \
  && check "#3872 and no loop of the gate is fed through a here document" ok \
  || check "#3872 and no loop of the gate is fed through a here document" "$feeds loops end in a here document, which bash skips whole where it cannot make the here document's file"

echo "payload write gate: the walk hands back each line as it stands (claude-config#3872)"
# The lines of a list, joined again, must be the list. The sizes are ones this fixture builds, not
# measured: 300 lines, some of 5,000 characters, longer than the block lines are cut off; one of
# 70,000, longer than the part blocks are cut off; empty ones; ones that begin with the bytes the
# gate marks a line with; a backslash, a letter of two bytes and a star.
WALKED="$(LC_ALL="$WALK_LOCALE" BASH_ENV="$FIX/list-fns.sh" bash -c '
nl="$(printf "\nx")"; nl="${nl%x}"
long="$(printf "%*s" 5000 "" | tr " " y)"; part="$(printf "%*s" 70000 "" | tr " " z)"; wide="$(printf "%*s" 300 "" | tr " " w)"
mark="$(printf "\001a\177b\\\\c\303\251 *")"
list=""; n=0
while [ "$n" -lt 300 ]; do
  n=$((n + 1))
  case $((n % 9)) in
    0) line="" ;;
    1) line="$long$n" ;;
    2) line="$mark$n" ;;
    *) line="/a/payload/$n/${wide:0:$((n % 300))}" ;;
  esac
  [ "$n" = 150 ] && line="$part"
  list="$list${list:+$nl}$line"
done
list_from "$list"; back=""; count=0
while list_next; do
  count=$((count + 1))
  if [ "$count" = 1 ]; then back="$LIST_LINE"; else back="$back$nl$LIST_LINE"; fi
done
[ "$back" = "$list" ] && echo "same $count" || echo "differs $count"
' 2>/dev/null)"
[ "$WALKED" = "same 300" ] \
  && check_utf8 "#3872 list_next hands back every line of a list of 300 as it stands, lines longer than a block and than a part, empty ones and marked ones among them" ok \
  || check_utf8 "#3872 list_next hands back every line of a list of 300 as it stands, lines longer than a block and than a part, empty ones and marked ones among them" "the lines walked, joined again, gave '$WALKED' where 'same 300' was expected"
# The ends of a list: none, one line, an empty line alone, and a last line that ends in a newline.
ENDS="$(BASH_ENV="$FIX/list-fns.sh" bash -c '
nl="$(printf "\nx")"; nl="${nl%x}"
walk(){ local out=""; list_from "$1"; while list_next; do out="$out[$LIST_LINE]"; done; printf "%s " "${out:--}"; }
walk ""; walk "a"; walk "$nl"; walk "a$nl"; walk "a${nl}b"; walk "a$nl${nl}b"; walk "${nl}a$nl$nl"
' 2>/dev/null)"
[ "$ENDS" = "- [a] [] [a] [a][b] [a][][b] [][a][] " ] \
  && check "#3872 list_next walks nothing of an empty list, an empty line where one stands, and no line after a list's last newline" ok \
  || check "#3872 list_next walks nothing of an empty list, an empty line where one stands, and no line after a list's last newline" "seven small lists were walked as '$ENDS'"

echo "payload write gate: a long list is walked in time that grows with its size, never with its size times its lines (claude-config#3872)"
WALK_COST="$(LC_ALL="$WALK_LOCALE" BASH_ENV="$FIX/list-fns.sh" WALK_LIST="$FIX/walk-list.txt" WALK_OUT="$FIX/walk-count" bash -c '
nl="$(printf "\nx")"; nl="${nl%x}"
line="$(printf "%*s" 200 "" | tr " " x)"; list=""; n=0
while [ "$n" -lt 2000 ]; do n=$((n + 1)); list="$list$line$n$nl"; done
printf "%s" "$list" > "$WALK_LIST"
by_read(){ local l c=0; while IFS= read -r l; do c=$((c + 1)); done < "$WALK_LIST"; echo "$c"; }
by_next(){ local c=0; list_from "$list"; while list_next; do c=$((c + 1)); done; echo "$c"; }
TIMEFORMAT=%R; r=""; w=""
for sample in 1 2 3; do
  r="$r $( { time by_read > "$WALK_OUT.read"; } 2>&1 )"
  w="$w $( { time by_next > "$WALK_OUT.next"; } 2>&1 )"
done
echo "$(cat "$WALK_OUT.read") $(cat "$WALK_OUT.next")$r$w"
' 2>/dev/null)"
# The limit is 300 times the control. Measured on bash 3.2.57 the walk is about 35 times it, and
# a cut of each line off the whole list about 2,000 times, so the limit stands between the two
# with room either side. The control is held to a hundredth of a second at the least, so a
# machine that reads the list faster than the clock here can tell does not make the limit nothing.
walk_verdict="$(awk -v cost="$WALK_COST" 'BEGIN {
    n = split(cost, f, " ")
    if (n != 8) { print "the walk was not timed: it gave \"" cost "\""; exit }
    if (f[1] != 2000 || f[2] != 2000) { print "the loop that reads walked " f[1] " lines and list_next " f[2] ", where the list has 2000"; exit }
    r = f[3] + 0; if (f[4] + 0 < r) r = f[4] + 0; if (f[5] + 0 < r) r = f[5] + 0
    w = f[6] + 0; if (f[7] + 0 < w) w = f[7] + 0; if (f[8] + 0 < w) w = f[8] + 0
    if (r < 0.01) r = 0.01
    if (w <= r * 300) print "ok"
    else printf "list_next took %.3f s at its least of three for 2000 lines of 200 characters, over 300 times the %.3f s of a loop that reads them from a file (%.0f times)\n", w, r, w / r }')"
check_utf8 "#3872 list_next walks 2,000 lines of 200 characters in under 300 times what a loop that reads them from a file takes, the least of three turns of each" "${walk_verdict:-the walk was not timed}"
echo "  timed: lines read, lines walked, three turns of the loop that reads, three of list_next: ${WALK_COST:-nothing}"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
