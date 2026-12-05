#!/usr/bin/env bash
# Tests for how the payload write gate walks a list it holds in a variable (claude-config#3872).
#
# The gate walks its lists in the shell, with no here document, because a loop fed through one is
# skipped whole where bash cannot make the here document's temporary file. It splits a list into
# its lines once (list_from) and hands them back one at a time (list_next). Only a list that holds
# an empty line, which a split would lose, is cut line by line off a small block (list_cut).
#
# Four things are held here: that every list the gate walks whole goes through list_next, that
# list_next hands back the lines the loop it took the place of read, that a walk leaves the shell
# as it found it, and what a walk costs. The cost is held twice. Once as a count the machine's
# load cannot move: the characters bash's own trace prints while a list is walked, which holds
# every value a command of the walk expands or assigns. And once as a ratio against a loop that
# reads the same list from a file, both timed here three times in turn with the least of each
# taken, so a busy machine slows both alike and no limit in seconds is leaned on.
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

# Five rows walk their lists in a UTF-8 locale, where bash counts a list in characters, a letter of
# two bytes is one of them, a byte that is no letter is still a byte of a name, and the walk costs
# most. The locale is one this machine has: a name it lacks falls back to C, where those rows would
# pass without having counted a character.
. "$DIR/lib/test_bad_byte_locale.sh" || {
  echo "FAIL: $(basename "$0"): lib/test_bad_byte_locale.sh is missing, so the rows that walk a list in a UTF-8 locale have no locale to run under."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
WALK_UTF8=yes
WALK_LOCALE="$(bad_byte_locale)" || WALK_UTF8=no
if [ "$WALK_UTF8" = no ]; then
  echo "SUITE-PART-UNMEASURED #3872 the write gate's walk of a list in a UTF-8 locale (five rows: every line of 300 as it stands, with an empty line among them and with none; the awkward names against a loop that reads them, and the shell left as it was found; and the time 2,000 lines take): this machine lists none of the UTF-8 locales lib/test_bad_byte_locale.sh looks for, so the walk would count bytes here, never characters"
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
# The three functions are taken from the gate's own file, so what is counted, timed and compared
# below is what the gate runs. A bash started with BASH_ENV naming that file has them before its
# first command.
sed -n '/^list_from(){/,/^}/p; /^list_cut(){/,/^}/p; /^list_next(){/,/^}/p' "$HOOK" > "$FIX/list-fns.sh"
found="$(grep -c -E '^list_(from|cut|next)\(\)\{' "$FIX/list-fns.sh")"
[ "$found" = 3 ] \
  && check "#3872 payload-write-gate.sh holds list_from, list_cut and list_next, once each" ok \
  || check "#3872 payload-write-gate.sh holds list_from, list_cut and list_next, once each" "$found of the three were found at the start of a line in payload-write-gate.sh, so what is walked below is not the whole of the gate's own walk"
# A first line cut off a WHOLE list is the costly form. It stands twice: inside list_cut, where
# the list is a block, and in the loop over the checkouts a call was noted for, whose list is one
# line a checkout and which runs inside another walk.
walks="$(grep -c 'while list_next; do' "$HOOK")"
cuts="$(grep -c -F "%%\$'\\n'*}" "$HOOK")"
[ "$walks" = 4 ] && [ "$cuts" = 2 ] \
  && check "#3872 the four lists the gate walks whole are walked by list_next, and a first line is cut off a list nowhere but in list_cut and in the loop over a call's checkouts" ok \
  || check "#3872 the four lists the gate walks whole are walked by list_next, and a first line is cut off a list nowhere but in list_cut and in the loop over a call's checkouts" "$walks loops walk by list_next where there were 4, and a first line is cut off a list in $cuts places where there were 2: a loop that cuts each line off the whole list reads the whole list again for every line"
feeds="$(grep -c 'done <<' "$HOOK")"
[ "$feeds" = 0 ] \
  && check "#3872 and no loop of the gate is fed through a here document" ok \
  || check "#3872 and no loop of the gate is fed through a here document" "$feeds loops end in a here document, which bash skips whole where it cannot make the here document's file"

echo "payload write gate: the walk hands back each line as it stands (claude-config#3872)"
# The lines of a list, joined again, must be the list. The sizes are ones this fixture builds, not
# measured: 300 lines, some of 5,000 characters, longer than the block lines are cut off; one of
# 70,000, longer than the part blocks are cut off; empty ones; ones that begin with the bytes the
# gate marks a line with; a backslash, a letter of two bytes and a star. Walked twice, because the
# gate walks a list two ways: with an empty line among the 300, which is cut off a block, and with
# a line of one space in each such place, which is split.
WALK_300='
nl="$(printf "\nx")"; nl="${nl%x}"
long="$(printf "%*s" 5000 "" | tr " " y)"; part="$(printf "%*s" 70000 "" | tr " " z)"; wide="$(printf "%*s" 300 "" | tr " " w)"
mark="$(printf "\001a\177b\\\\c\303\251 *")"
list=""; n=0
while [ "$n" -lt 300 ]; do
  n=$((n + 1))
  case $((n % 9)) in
    0) line="$WALK_NINTH" ;;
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
'
WALKED="$(LC_ALL="$WALK_LOCALE" BASH_ENV="$FIX/list-fns.sh" WALK_NINTH="" bash -c "$WALK_300" 2>/dev/null)"
[ "$WALKED" = "same 300" ] \
  && check_utf8 "#3872 list_next hands back every line of a list of 300 as it stands, lines longer than a block and than a part, empty ones and marked ones among them" ok \
  || check_utf8 "#3872 list_next hands back every line of a list of 300 as it stands, lines longer than a block and than a part, empty ones and marked ones among them" "the lines walked, joined again, gave '$WALKED' where 'same 300' was expected"
WALKED="$(LC_ALL="$WALK_LOCALE" BASH_ENV="$FIX/list-fns.sh" WALK_NINTH=" " bash -c "$WALK_300" 2>/dev/null)"
[ "$WALKED" = "same 300" ] \
  && check_utf8 "#3872 and every line of 300 with no empty line among them, which are split and never cut: a line of one space, lines longer than a block and than a part and marked ones among them" ok \
  || check_utf8 "#3872 and every line of 300 with no empty line among them, which are split and never cut: a line of one space, lines longer than a block and than a part and marked ones among them" "the lines walked, joined again, gave '$WALKED' where 'same 300' was expected"
# The ends of a list: none, one line, an empty line alone, and a last line that ends in a newline.
ENDS="$(BASH_ENV="$FIX/list-fns.sh" bash -c '
nl="$(printf "\nx")"; nl="${nl%x}"
walk(){ local out=""; list_from "$1"; while list_next; do out="$out[$LIST_LINE]"; done; printf "%s " "${out:--}"; }
walk ""; walk "a"; walk "$nl"; walk "a$nl"; walk "a${nl}b"; walk "a$nl${nl}b"; walk "${nl}a$nl$nl"
' 2>/dev/null)"
[ "$ENDS" = "- [a] [] [a] [a][b] [a][][b] [][a][] " ] \
  && check "#3872 list_next walks nothing of an empty list, an empty line where one stands, and no line after a list's last newline" ok \
  || check "#3872 list_next walks nothing of an empty list, an empty line where one stands, and no line after a list's last newline" "seven small lists were walked as '$ENDS'"
# What a walk holds, which is a matter of cost alone: bash 3.2 finds a line by its number by
# counting from the first line it still holds, so a line kept after it is handed back, or left
# over from a walk that was ended early, is counted past again for every line after it. Asked of
# a list that is split and of one that is cut.
HELD="$(BASH_ENV="$FIX/list-fns.sh" bash -c '
nl="$(printf "\nx")"; nl="${nl%x}"
split=""; n=0
while [ "$n" -lt 300 ]; do n=$((n + 1)); split="$split/a/payload/$n$nl"; done
cut="$split${nl}last"
after_all(){ list_from "$1"; while list_next; do :; done; printf "%s " "${#LIST_LINES[@]}"; }
after_part(){ local c=0; list_from "$1"; while list_next; do c=$((c + 1)); [ "$c" -lt 10 ] || break; done; list_from "$2"; printf "%s " "${#LIST_LINES[@]}"; }
after_all "$split"; after_all "$cut"
after_part "$split" "a${nl}b"; after_part "$split" "a$nl${nl}b"; after_part "$cut" "a${nl}b"; after_part "$cut" "a$nl${nl}b"
' 2>/dev/null)"
held_whole="$(printf '%s\n' "$HELD" | awk '{ print $1, $2 }')"
held_early="$(printf '%s\n' "$HELD" | awk '{ print $3, $4, $5, $6 }')"
[ "$held_whole" = "0 0" ] \
  && check "#3872 list_next keeps no line it has handed back: once 300 lines are walked the walk holds none, split or cut" ok \
  || check "#3872 list_next keeps no line it has handed back: once 300 lines are walked the walk holds none, split or cut" "after two lists of 300 and 302 lines were walked whole, then four walks started after one left at its tenth line, the walk held '$HELD' lines where '0 0 2 3 2 3 ' was expected"
[ "$held_early" = "2 3 2 3" ] \
  && check "#3872 and a walk started after one that was left early holds the lines of its own list alone" ok \
  || check "#3872 and a walk started after one that was left early holds the lines of its own list alone" "after two lists of 300 and 302 lines were walked whole, then four walks started after one left at its tenth line, the walk held '$HELD' lines where '0 0 2 3 2 3 ' was expected"

echo "payload write gate: the walk reads the lines the loop it took the place of read (claude-config#3872)"
# The names a shell could read as something other than a name, one a line: spaces at either end,
# a backslash, a leading dash, letters that are not ASCII, bytes that are no letter in UTF-8 (one
# of them where a letter of two bytes would end), patterns that match the files of the folder the
# walk stands in, words that read as an assignment or as an element of an array, the bytes the
# gate marks a line with, and a carriage return. Each list is walked by list_next and read by the
# loop the gate had, while IFS= read -r, from a file that holds what a here document handed that
# loop: the list and a newline. That newline makes the loop read one empty line more after a list
# that is empty or ends in a newline, which the walk does not hand back; that one line is added to
# the walk's side, and nothing else is, before the two are compared.
WALK_DIR="$FIX/names"
mkdir -p "$WALK_DIR"
: > "$WALK_DIR/a"; : > "$WALK_DIR/b"; : > "$WALK_DIR/ab"; : > "$WALK_DIR/5=x"; : > "$WALK_DIR/x=y"
{
  printf 'a b\n lead\ntrail \n\tboth\t\nback\\slash\nends in a backslash\\\n\\n two characters\n'
  printf -- '-n\n-e\n--\n-\ncaf\303\251\n\346\227\245\346\234\254\n\377\nbad \303\ncut short \342\202\n\360\237\n'
  printf '*\n?\n[a-z]*\n[5]=x\n[0]=first\nx=y\n~\n~/x\n{a,b}\n$HOME\n$(echo hi)\n`id`\n\047single\047\n"double"\n'
  printf '\001one\n\002two\n\003three\n\004four\tfields\n\005five\n\177del\nmid\001dle\177\n\001\n\177\n'
  printf 'carriage\r\n#hash\n!bang\n;semi\n/a/payload/hooks/x.sh\n?/payload/x\n'
} > "$FIX/names.txt"
WALK_SAME='
set -u
nl="$(printf "\nx")"; nl="${nl%x}"
cd "$WALK_DIR" || exit 1
names="$(cat "$WALK_NAMES"; printf x)"; names="${names%x}"; names="${names%"$nl"}"
same=0; kept=0; asked=0
compare(){
  local list="$1" got="" ref="" l before="$-|${IFS-unset}"
  printf "%s\n" "$list" > "$WALK_FILE"
  while IFS= read -r l; do ref="$ref<${#l}:$l>"; done < "$WALK_FILE"
  list_from "$list"
  while list_next; do got="$got<${#LIST_LINE}:$LIST_LINE>"; done
  [ "$-|${IFS-unset}" = "$before" ] && kept=$((kept + 1))
  case "$list" in ""|*"$nl") got="$got<0:>" ;; esac
  asked=$((asked + 1)); [ "$got" = "$ref" ] && same=$((same + 1))
  return 0
}
compare "$names"; compare "$names$nl"
while IFS= read -r one; do compare "$one"; compare "$one$nl"; done < "$WALK_NAMES"
compare ""; compare "$nl"
compare "$nl$names"; compare "$names$nl${nl}last"; compare "$names$nl$nl"
set -f
compare "$names"; compare "$nl$names"
set +f
IFS=":"; compare "$names"; compare "$nl$names"
unset IFS; compare "$names"; compare "$nl$names"
echo "$same $kept $asked"
'
# 46 names: the whole list twice, each name alone twice, 2 empty lists, 3 lists with an empty line,
# then the whole list with and without an empty line under each of three states of the shell.
WALK_ASKED=105
same_rows(){ # same_rows <check or check_utf8> <the locale> <how the rows name it>
  local out same kept asked
  out="$(LC_ALL="$2" BASH_ENV="$FIX/list-fns.sh" WALK_DIR="$WALK_DIR" WALK_NAMES="$FIX/names.txt" WALK_FILE="$FIX/read-list.txt" bash -c "$WALK_SAME" 2>/dev/null)"
  same="${out%% *}"; asked="${out##* }"; kept="${out#* }"; kept="${kept%% *}"
  [ "$out" = "$WALK_ASKED $kept $WALK_ASKED" ] \
    && "$1" "#3872 list_next hands back the lines a loop that reads the list reads, $3: names with a space, a backslash, a leading dash, letters that are not ASCII, bytes that are no letter, patterns that match files, the gate's marks; whole, each alone, with a last newline and without, with an empty line and with none" ok \
    || "$1" "#3872 list_next hands back the lines a loop that reads the list reads, $3: names with a space, a backslash, a leading dash, letters that are not ASCII, bytes that are no letter, patterns that match files, the gate's marks; whole, each alone, with a last newline and without, with an empty line and with none" "${same:-no} of ${asked:-no} lists gave the lines the reading loop gave, where all of $WALK_ASKED were to"
  [ "$kept" = "$WALK_ASKED" ] \
    && "$1" "#3872 and a walk leaves the shell's IFS and its options as it found them, $3: globbing on and off, IFS as it starts, set and unset" ok \
    || "$1" "#3872 and a walk leaves the shell's IFS and its options as it found them, $3: globbing on and off, IFS as it starts, set and unset" "IFS and the options were as before after ${kept:-no} of $WALK_ASKED walks"
}
same_rows check C "in the C locale"
if [ "$WALK_UTF8" = yes ]; then same_rows check_utf8 "$WALK_LOCALE" "in a UTF-8 locale"; fi

echo "payload write gate: a walk handles each character of a list a few times, however long the list (claude-config#3872)"
# What a walk costs, in a count the machine's load cannot move: the characters bash's own trace
# (set -x) prints while the list is walked. Every word a command of the walk expands and every
# value it assigns is printed there once, so a walk that cuts each line off a block prints the
# block again for every line, and one that cuts its blocks off the whole list prints what is left
# of the list again for every block. Read on bash 3.2.57 on 2026-11-30, for lines of 250
# characters: a split prints 2.4 characters for each character of the list at 1,000 lines
# and at 8,000; the cut off a block printed 43 at 1,000 lines and 71 at 8,000. The limits stand
# between the two, with room for a bash whose trace says a little more of the same commands.
# The third list is the first with an empty line and one line more after it, so it is cut off a
# block: that prints 47, where a cut of each line off the whole list printed 509, and its limit
# stands between those.
WALK_HANDLED="$(BASH_ENV="$FIX/list-fns.sh" bash -c '
nl="$(printf "\nx")"; nl="${nl%x}"
line="$(printf "%*s" 249 "" | tr " " x)"; small=""; n=0
while [ "$n" -lt 1000 ]; do n=$((n + 1)); small="$small$line$nl"; done
large="$small$small"; large="$large$large"; large="$large$large"
holed="$small${nl}last"
handled(){ { set -x; list_from "$1"; while list_next; do :; done; set +x; } 2>&1 | wc -c; }
walked(){ local c=0; list_from "$1"; while list_next; do c=$((c + 1)); done; echo "$c"; }
echo "${#small} $(walked "$small") $(handled "$small") ${#large} $(walked "$large") $(handled "$large") $(walked "$holed") $(handled "$holed")"
' 2>/dev/null)"
handled_verdict(){ # handled_verdict <each|growth|cut>
  awk -v got="$WALK_HANDLED" -v ask="$1" 'BEGIN {
    n = split(got, f, " ")
    if (n != 8) { print "the walk was not traced: it gave \"" got "\""; exit }
    if (f[1] != 250000 || f[2] != 1000 || f[4] != 2000000 || f[5] != 8000 || f[7] != 1002) { print "the lists were " f[1] " and " f[4] " characters and list_next walked " f[2] ", " f[5] " and " f[7] " lines, where 250000 and 2000000 characters hold 1000 and 8000, and the list with an empty line holds 1002"; exit }
    if (ask == "each") {
      if (f[3] <= 6 * f[1]) print "ok"
      else printf "bash handled %d characters to walk 1,000 lines of 250, which is %.1f for each character of the list, where a split handles under 3 and the limit is 6\n", f[3], f[3] / f[1]
    } else if (ask == "growth") {
      if (f[6] <= 8.8 * f[3]) print "ok"
      else printf "bash handled %d characters to walk 8,000 lines and %d to walk 1,000, which is %.1f times as many for 8 times the list, where the limit is 8.8\n", f[6], f[3], f[6] / f[3]
    } else {
      if (f[8] <= 150 * f[1]) print "ok"
      else printf "bash handled %d characters to walk 1,000 lines of 250 with an empty line among them, which is %.0f for each character of the list, where a cut off a block handles 47 and the limit is 150\n", f[8], f[8] / f[1]
    } }'
}
check "#3872 list_next walks 1,000 lines of 250 characters with bash handling no more than 6 characters for each character of the list" "$(handled_verdict each)"
check "#3872 and 8,000 such lines with no more than 8.8 times what 1,000 take: what a walk handles grows with the list, never faster" "$(handled_verdict growth)"
check "#3872 and the same 1,000 lines with an empty line among them, which are cut and never split, with no more than 150 characters for each: the lines are cut off a block, never off the whole list" "$(handled_verdict cut)"
echo "  traced: characters, lines walked and characters handled, for 1,000 lines and for 8,000, then lines walked and characters handled for the 1,000 with an empty line: ${WALK_HANDLED:-nothing}"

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
