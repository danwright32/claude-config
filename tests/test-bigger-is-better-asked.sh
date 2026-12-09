#!/bin/bash
# Every question the bigger is better guard asks Dan is built one way (claude-config#4375): from
# parts, by hooks/asked.ts. Most of its pickers are never one object a scan could match, so this
# reads the code that writes a question, in the mod's hooks/*.ts:
#   - every caller of owe(, which kept a question in the words a feature handed it and is deleted
#     (#4403), so that none comes back;
#   - every write of an owed question under a format number, the formats built from parts
#     included, whether the number is written out or chosen between two, and every literal format
#     number in hooks/owed.ts;
#   - every `header:` and every header set as a constant, which is where a picker is worded by hand.
# Each line found must be on the named list below, once: the offer's two pickers, which
# hooks/offer.ts words from the offer's own store (#4364); the BATCH of a night's keep or build
# bigger questions, one picker of tick boxes hooks/batch.ts words (#4561); the PARTS a feature hands the
# constructor and the places that keep what it built; a RECORD, the write of a job's own record
# (an urgent patch, a release), which holds no words of a question, since its question is built
# from parts out of that record when it is first asked or held for; a picker NOT YET MOVED onto
# the constructor, each with the issue that moves it; or a line that only reads (a type, a reader,
# the constructor's own parts). A line found that is not listed fails, and a listed one that is
# gone fails, so the list cannot go stale. No picker is NOT YET MOVED since #4403, and the kind
# stays for one a later change must add.
#
# Each rule is seen to fail in every run, on a copy of the hooks or of the list changed the way it
# guards against.
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
pass=0; fail=0
check(){   # $1 = name  $2 = "ok" or the evidence of failure
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}

HOOKS="$ROOT/payload/mods/bigger-is-better/hooks"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-asked.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

# What is looked for, each an extended regular expression a line of hooks/*.ts is matched against.
OWE='(^|[^A-Za-z0-9_.])owe\('
# A format number follows "v: " at once, or after the test that chooses between two of them.
WRITER='v: ([^,}]*[^A-Za-z0-9_])?(OWED_FORMAT|WORDED_FORMAT|REMOTELESS_FORMAT|DISPATCHED_FORMAT|ASKED_FORMAT|TIED_ASKED_FORMAT)([^A-Za-z0-9_]|$)'
LITERAL='(^|[^A-Za-z0-9_])v: [0-9]+([^0-9]|$)'
HEADER="(^|[^A-Za-z0-9_])(header:|const header = ')"

# The named list. One line an entry: kind | file | a regular expression the line's text, its
# leading spaces taken off, matches | how many lines it covers | the issue | the reason.
# A kind is OFFER, BATCH, PARTS, RECORD, NOT YET MOVED or READS. No expression holds a "|".
read -r -d '' LIST <<'EOF' || true
OFFER|offer.ts|^return \{ question: oneVersionLines\(offer\)\.map.*header: 'One version'|1|#4364|the picker of no bigger version keeps the wording it had, by Dan's decision of 2026-12-05, and is worded by offer.ts from the offer's own store
OFFER|offer.ts|^return \{ question: twoVersionsQuestion\(offer\), header: 'Two versions'|1|#4364|the picker of two versions is worded by offer.ts from the offer's own store, and its facts are laid out by mod-kit's questionlayout.ts
BATCH|batch.ts|header: HEADER,|3|#4561|the night's keep or build bigger questions asked as one picker (tick boxes, a stated answer or its read back), which batch.ts words from the night's rows, since the constructor in hooks/asked.ts asks for one pick and has no tick boxes
PARTS|results.ts|header: 'Result'|3|#4375|the parts of the four result pickers, which hooks/asked.ts builds each question from
PARTS|owed.ts|^v: ASKED_FORMAT,$|1|#4375|oweAsked keeps a question the constructor built from parts
PARTS|owed.ts|^return \{ \.\.\.rest, v: ASKED_FORMAT, called, parts: made\.asked \}$|1|#4375|converted rewrites an older question in place as one the constructor built from parts
PARTS|results.ts|^header: 'Removal',$|1|#4402|the parts of the deleted file question, which hooks/asked.ts builds it from
PARTS|pairings.ts|^header: 'Pairing',$|2|#4402|the parts of the two pairing questions, which hooks/asked.ts builds each from
PARTS|owed.ts|^header: 'Deeper fix',$|1|#4403|the parts of the deeper fix question, which hooks/asked.ts builds it from
PARTS|owed.ts|^const header = 'On return'$|1|#4403|the parts of the on return questions, which hooks/asked.ts builds each from
PARTS|owed.ts|^return \{ \.\.\.was, v: was\.dispatched !== undefined \? TIED_ASKED_FORMAT : ASKED_FORMAT, called, parts: made\.asked \}$|1|#4403|wordedAs rewrites the record of a job in place as a question the constructor built from parts
RECORD|owed.ts|^return \{ id, written: await keepOwed\(\$, \{ v: OWED_FORMAT, id, kind: 'urgent'|1|#4403|the urgent tool keeps the record of a patch, which holds no words of a question
RECORD|owed.ts|^v: OWED_FORMAT,$|1|#4403|the release tool keeps the record of a release, which holds no words of a question
RECORD|owed.ts|v: REMOTELESS_FORMAT, remoteless:|1|#4403|remotelessSaid marks the record of a patch that holds no words yet as one GitHub cannot be asked about
RECORD|owed.ts|^return \{ \.\.\.rest, v: OWED_FORMAT \}$|1|#4403|remoteFound takes that mark off the record of a patch that holds no words yet
RECORD|owed.ts|^const withTie = .*v: was\.parts !== undefined \? TIED_ASKED_FORMAT : DISPATCHED_FORMAT, dispatched: tie|1|#4403|withTie writes a dispatch's issue onto a patch's record, under the format that keeps its parts where it holds them
READS|owed.ts|^const owed: Owed = \{ v: 1, id, kind: x\.kind|1|-|readOwed1
READS|owed.ts|^v: 2,$|1|-|readOwed2
READS|owed.ts|^return \{ owed: \{ \.\.\.read\.owed, v: 3, remoteless:|1|-|readOwed3
READS|owed.ts|^const owed: Owed = \{ v: 4, id, kind: x\.kind|1|-|readOwed4
READS|owed.ts|^return \{ owed: \{ \.\.\.read\.owed, v: 5, dispatched:|1|-|readOwed5
READS|owed.ts|^worded: \{ about: said\.about, lines: lines\.filter\(words\), header: said\.header|1|-|readOwed2
READS|owed.ts|^export type Worded = |1|-|the type of a question in format 2
READS|owed.ts|^if \(o\.worded !== undefined\) return \{ question: o\.worded\.lines\.join|1|-|pickerOf asks a format 2 question as it is stored
READS|offer.ts|^export type Picker = |1|-|the type of a picker
READS|owed.ts|^return \{ owed: \{ \.\.\.read\.owed, v: 6, dispatched:|1|-|readOwed6
READS|owed.ts|^v: 1 . 2 . 3 . 4 . 5 . 6$|1|-|the type of a stored question, whose format numbers are joined by bars
READS|asked.ts|^header: string$|1|-|the constructor's parts
READS|asked.ts|^const pickerFrom = \(header: string|1|-|the constructor's picker
EOF

# Each line found in a folder of hooks: file, line number and its text without its leading spaces.
found(){   # $1 = the hooks folder
  local f base
  for f in "$1"/*.ts; do
    [ -f "$f" ] || continue
    base="$(basename "$f")"
    grep -n -E "$OWE|$WRITER|$HEADER" "$f" | grep -v -E 'function owe\(' | sed "s/^/$base	/"
    [ "$base" = owed.ts ] && grep -n -E "$LITERAL" "$f" | grep -v -E "$WRITER" | sed "s/^/$base	/"
  done | awk -F'\t' '{ sub(/:/, "\t", $2); print }' OFS='\t' | sed -E 's/\t([0-9]+)\t[[:space:]]+/\t\1\t/' | sort -u
}

# "ok" where every line found is listed once and every entry covers its count, or what is not.
judged(){   # $1 = the hooks folder
  local hits out='' file line text n kind lfile re count issue reason got
  hits="$(found "$1")"
  [ -n "$hits" ] || { echo "no question writer and no header was found under $1, so nothing was judged"; return; }
  while IFS=$'\t' read -r file line text; do
    [ -n "$file" ] || continue
    n=0
    while IFS='|' read -r kind lfile re count issue reason; do
      [ "$lfile" = "$file" ] && printf '%s\n' "$text" | grep -q -E -- "$re" && n=$((n + 1))
    done <<<"$LIST"
    if [ "$n" -eq 0 ]; then
      out="$out hooks/$file:$line is not on the list ($(printf '%s' "$text" | cut -c1-100)). A question the guard asks is built from parts by hooks/asked.ts; a picker not moved yet goes on the list with the issue that moves it."
    elif [ "$n" -gt 1 ]; then
      out="$out hooks/$file:$line matches $n entries of the list, and each line is listed once."
    fi
  done <<<"$hits"
  while IFS='|' read -r kind lfile re count issue reason; do
    [ -n "$kind" ] || continue
    got="$(printf '%s\n' "$hits" | awk -F'\t' -v f="$lfile" '$1 == f { print $3 }' | grep -c -E -- "$re")"
    [ "$got" -eq "$count" ] || out="$out The entry \"$kind $issue: $reason\" covers $count line(s) of hooks/$lfile and $got were found: take a moved or deleted one off the list."
  done <<<"$LIST"
  if [ -z "$out" ]; then echo ok; else echo "${out# }"; fi
}

# "ok" where no entry of a named list is a picker NOT YET MOVED under an issue that has moved its
# pickers, or the issue, file and expression of each that is. An issue named here has built its
# pickers from parts, so listing one of them as not moved again would let it be built another way.
MOVED_UNDER='#4375 #4402 #4403'
none_for_moved(){   # $1 = a named list
  local named
  named="$(printf '%s\n' "$1" | awk -F'|' -v moved="$MOVED_UNDER" 'BEGIN { n = split(moved, m, " "); for (i = 1; i <= n; i++) done[m[i]] = 1 } $1 == "NOT YET MOVED" && ($5 in done) { printf " %s %s %s;", $5, $2, $3 }')"
  if [ -z "$named" ]; then echo ok; else echo "the list names a picker NOT YET MOVED under an issue that moved its pickers ($MOVED_UNDER):$named"; fi
}

expected=3
check "every question writer and every header in the guard's hooks is on the named list, once" "$(judged "$HOOKS")"
check "no picker waits on #4375, #4402 or #4403 to be moved" "$(none_for_moved "$LIST")"
entries="$(printf '%s\n' "$LIST" | grep -c .)"
moved="$(printf '%s\n' "$LIST" | grep -c '^NOT YET MOVED|.*|#4[0-9]\{3\}|')"
not_moved="$(printf '%s\n' "$LIST" | grep -c '^NOT YET MOVED|')"
if [ "$moved" -eq "$not_moved" ] && [ "$entries" -gt 0 ]; then
  check "each picker not moved yet names its issue" ok
else
  check "each picker not moved yet names its issue" "$((not_moved - moved)) of $not_moved NOT YET MOVED entries name no issue"
fi

# ---- Each rule seen to fail, on a copy of the hooks or of the list changed the way it guards against ----
copy(){ rm -rf "$TMP/$1"; mkdir -p "$TMP/$1"; cp "$HOOKS"/*.ts "$TMP/$1/"; }
copy added
printf '\nexport const extra = async ($: never) => owe($, { header: %s })\n' "'Hand made'" >>"$TMP/added/pairings.ts"
said="$(judged "$TMP/added")"
case "$said" in
  *"hooks/pairings.ts:"*"is not on the list"*) check "a question built another way fails" ok ;;
  *) check "a question built another way fails" "a copy with a hand worded question owed in pairings.ts was answered with: ${said:0:200}" ;;
esac
copy gone
sed "s/header: 'Removal',/heading: 'Removal',/" "$HOOKS/results.ts" >"$TMP/gone/results.ts"
if cmp -s "$TMP/gone/results.ts" "$HOOKS/results.ts"; then
  check "a listed picker that is gone fails" "the edit this check makes matched nothing in hooks/results.ts, so nothing was proved"
else
  said="$(judged "$TMP/gone")"
  case "$said" in
    *"#4402: the parts of the deleted file question, which hooks/asked.ts builds it from\" covers 1 line(s) of hooks/results.ts and 0 were found"*) check "a listed picker that is gone fails" ok ;;
    *) check "a listed picker that is gone fails" "a copy with the deleted file question's header taken out was answered with: ${said:0:200}" ;;
  esac
fi
copy writes
printf '\nexport const byHand = (was: never) => ({ ...was, v: ASKED_FORMAT, parts: { header: %s } })\n' "'Result'" >>"$TMP/writes/pairings.ts"
said="$(judged "$TMP/writes")"
case "$said" in
  *"hooks/pairings.ts:"*"is not on the list"*) check "a question kept as built from parts outside the two listed writers fails" ok ;;
  *) check "a question kept as built from parts outside the two listed writers fails" "a copy of pairings.ts writing a question as built from parts was answered with: ${said:0:200}" ;;
esac
copy back
sed "s/const owed = await oweAsked(/const owed = await owe(/" "$HOOKS/results.ts" >"$TMP/back/results.ts"
if cmp -s "$TMP/back/results.ts" "$HOOKS/results.ts"; then
  check "a result picker owed in handed words again fails" "the edit this check makes matched nothing in hooks/results.ts, so nothing was proved"
else
  said="$(judged "$TMP/back")"
  case "$said" in
    *"hooks/results.ts:"*"is not on the list"*) check "a result picker owed in handed words again fails" ok ;;
    *) check "a result picker owed in handed words again fails" "a copy of results.ts owing a result question through owe( was answered with: ${said:0:200}" ;;
  esac
fi
# A moved question owed in handed words again, at the line that owes it. $1 = the file, $2 = the
# line that owes it from parts, $3 = that line owing it through owe(, $4 = what the question is
# called.
owed_again(){
  copy again
  sed "s/$2/$3/" "$HOOKS/$1" >"$TMP/again/$1"
  if cmp -s "$TMP/again/$1" "$HOOKS/$1"; then
    check "$4 owed in handed words again fails" "the edit this check makes matched nothing in hooks/$1, so nothing was proved"
    return
  fi
  said="$(judged "$TMP/again")"
  case "$said" in
    *"hooks/$1:"*"is not on the list"*) check "$4 owed in handed words again fails" ok ;;
    *) check "$4 owed in handed words again fails" "a copy of $1 owing it through owe( was answered with: ${said:0:200}" ;;
  esac
}
owed_again results.ts 'const made = await oweAsked(' 'const made = await owe(' "the deleted file question"
owed_again pairings.ts 'const asked = await oweAsked(' 'const asked = await owe(' "a pairing question"
copy dispatched
printf '\nexport const tiedAgain = (was: never) => ({ ...was, v: DISPATCHED_FORMAT, remoteless: null })\n' >>"$TMP/dispatched/results.ts"
said="$(judged "$TMP/dispatched")"
case "$said" in
  *"hooks/results.ts:"*"is not on the list"*) check "a format 5 write built by hand outside the one listed fails" ok ;;
  *) check "a format 5 write built by hand outside the one listed fails" "a copy of results.ts writing format 5 was answered with: ${said:0:200}" ;;
esac
# judged reads the list as given, so a list that relists a result picker as not moved passes it.
said="$(none_for_moved "$LIST
NOT YET MOVED|results.ts|^const owed = await owe\(|1|#4375|a result picker owed in handed words again")"
case "$said" in
  *"#4375 results.ts ^const owed = await owe"*) check "a list naming a picker NOT YET MOVED under #4375 fails" ok ;;
  *) check "a list naming a picker NOT YET MOVED under #4375 fails" "a copy of the list relisting a result picker under #4375 was answered with: ${said:0:200}" ;;
esac
said="$(none_for_moved "$LIST
NOT YET MOVED|pairings.ts|^const asked = await owe\(|1|#4402|the two pairing questions")"
case "$said" in
  *"#4402 pairings.ts ^const asked = await owe"*) check "a list naming a picker NOT YET MOVED under #4402 fails" ok ;;
  *) check "a list naming a picker NOT YET MOVED under #4402 fails" "a copy of the list relisting a pairing question under #4402 was answered with: ${said:0:200}" ;;
esac
said="$(none_for_moved "$LIST
NOT YET MOVED|owed.ts|^header: 'On return',$|2|#4403|the two on return questions")"
case "$said" in
  *"#4403 owed.ts ^header: 'On return'"*) check "a list naming a picker NOT YET MOVED under #4403 fails" ok ;;
  *) check "a list naming a picker NOT YET MOVED under #4403 fails" "a copy of the list relisting the on return questions under #4403 was answered with: ${said:0:200}" ;;
esac
copy worded
printf "\nexport const deeperByHand = {\n  header: 'Deeper fix',\n}\n" >>"$TMP/worded/owed.ts"
said="$(judged "$TMP/worded")"
case "$said" in
  *"#4403: the parts of the deeper fix question, which hooks/asked.ts builds it from\" covers 1 line(s) of hooks/owed.ts and 2 were found"*) check "a second deeper fix question worded by hand fails" ok ;;
  *) check "a second deeper fix question worded by hand fails" "a copy of owed.ts with a second Deeper fix header was answered with: ${said:0:200}" ;;
esac
copy constant
printf "\nconst header = 'On return'\nexport const returnByHand = { question: 'Build it?', header }\n" >>"$TMP/constant/results.ts"
said="$(judged "$TMP/constant")"
case "$said" in
  *"hooks/results.ts:"*"is not on the list (const header = 'On return')"*) check "a header worded by hand as a constant fails" ok ;;
  *) check "a header worded by hand as a constant fails" "a copy of results.ts setting a header as a constant was answered with: ${said:0:200}" ;;
esac
copy chosen
printf '\nexport const keptByHand = (was: { parts?: object }) => ({ ...was, v: was.parts !== undefined ? TIED_ASKED_FORMAT : ASKED_FORMAT })\n' >>"$TMP/chosen/pairings.ts"
said="$(judged "$TMP/chosen")"
case "$said" in
  *"hooks/pairings.ts:"*"is not on the list"*) check "a question kept under a format chosen between two, outside the listed writers, fails" ok ;;
  *) check "a question kept under a format chosen between two, outside the listed writers, fails" "a copy of pairings.ts writing a question under a chosen format was answered with: ${said:0:200}" ;;
esac
expected=$((expected + 13))

# Judged by the count run against the count expected, so a check that never ran is a failure.
ran=$((pass + fail))
[ "$ran" -eq "$expected" ] && check "all $expected checks ran" ok || check "all the checks ran" "$ran ran of $expected expected"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
