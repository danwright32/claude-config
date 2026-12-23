#!/usr/bin/env bash

# git keeps every push of this suite on this machine. It stays the first line of code and the
# variable is named nowhere else, or the merge gates refuse the suite's run (lib/merge-target.sh).
export GIT_ALLOW_PROTOCOL=file
# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HOOK_DIR/lib/merge-script-route-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-script-route-harness.sh is missing, so there is no throwaway repository and no reader to ask. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

msr_long_world
msr_cost_world

echo "merge-script-route: finding a command among the records kept costs the same however many are kept (#3772)"

# Where a push runs is asked of each push of a script by its text (ps__record_of), so a lookup
# that walks every record kept costs four times the work for twice the pushes. Work counted as
# above, for the lookups alone: each command of a reading looked up once, in a store emptied
# first. Each has to be found at its own place in the reading, the lowest place its text is kept
# at, and not at the copy kept after the reading for a command that is alone.
lookup_steps() {  # $1 = how many commands ; prints the commands run to look each of them up
  : > "$LONG/lookup-$1"
  (
    lookup_n=0; lookup_all=()
    while [ "$lookup_n" -lt "$1" ]; do
      lookup_all[$lookup_n]="$(printf 'git push origin topic-%05d' "$lookup_n")"; lookup_n=$((lookup_n + 1))
    done
    ps__forget; ps__read "$(printf '%s\n' "${lookup_all[@]}")" || :
    lookup_n=0; lookup_right=0
    set -T; trap 'printf x >&9' DEBUG
    for lookup_text in "${lookup_all[@]}"; do
      if ps__record_of "$lookup_text" && [ "$PS__REC" -eq "$lookup_n" ]; then lookup_right=$((lookup_right + 1)); fi
      lookup_n=$((lookup_n + 1))
    done
    trap - DEBUG
    ps__record_of 'a command no reading holds'; printf '%s %s %s' "$lookup_right" "$?" "${#PS__R_TEXT[@]}" > "$LONG/lookup-$1.found"
  ) 9>> "$LONG/lookup-$1"
  wc -c < "$LONG/lookup-$1" | tr -d ' '
}
lookup_few_count=200
lookup_many_count=$((lookup_few_count * 2))
lookup_few="$(lookup_steps "$lookup_few_count")"
lookup_many="$(lookup_steps "$lookup_many_count")"
if [ "$(cat "$LONG/lookup-$lookup_many_count.found")" = "$lookup_many_count 1 $((lookup_many_count * 2))" ]; then pass
else fail "control: of $lookup_many_count commands of one reading, those found at their own place, the answer for a command no reading holds, and the records kept were [$(cat "$LONG/lookup-$lookup_many_count.found")], not [$lookup_many_count 1 $((lookup_many_count * 2))]"; fi
if [ "$lookup_few" -gt "$((lookup_few_count * 3))" ]; then pass
else fail "control: looking up $lookup_few_count commands counted $lookup_few commands run, too few to be the lookups, so the trap counted nothing"; fi
if [ "$((lookup_many * 2))" -le "$((lookup_few * 5))" ]; then pass
else fail "looking up each of $lookup_many_count commands of a reading cost $lookup_many commands run where $lookup_few_count cost $lookup_few: more than two and a half times the work for twice the commands"; fi

# The number a text is filed under is worked out from its letters and digits, so commands of
# one length that differ only in the signs between them share it, and a lookup that compares
# every text filed under one number costs four times the work for twice the texts. Work counted
# as above: a text whose lines differ only in dashes and dots is kept, and each line is then
# looked up as a record and as a reading. The first line stands again at the end, and is still
# found at the first of its two places.
signs_steps() {  # $1 = how many lines ; prints the commands run to look each of them up, both ways
  : > "$LONG/signs-$1"
  (
    signs_n=0; signs_all=()
    while [ "$signs_n" -lt "$1" ]; do
      signs_w=""; signs_b=0
      while [ "$signs_b" -lt 12 ]; do
        if [ "$(( (signs_n >> signs_b) & 1 ))" = 1 ]; then signs_w+="-"; else signs_w+="."; fi
        signs_b=$((signs_b + 1))
      done
      signs_all[$signs_n]="echo topic$signs_w"; signs_n=$((signs_n + 1))
    done
    ps__key "${signs_all[0]}"; signs_first=$PS__K; ps__key "${signs_all[$(($1 / 2))]}"; signs_mid=$PS__K; ps__key "${signs_all[$(($1 - 1))]}"
    signs_shared=0; if [ "$signs_first" = "$signs_mid" ] && [ "$signs_first" = "$PS__K" ]; then signs_shared=1; fi
    ps__forget; ps__read "$(printf '%s\n' "${signs_all[@]}" "${signs_all[0]}")" || :
    signs_n=0; signs_recs=0; signs_reads=0
    set -T; trap 'printf x >&9' DEBUG
    for signs_t in "${signs_all[@]}"; do
      if ps__record_of "$signs_t" && [ "$PS__REC" -eq "$signs_n" ]; then signs_recs=$((signs_recs + 1)); fi
      if ps__held "$signs_t" && [ "${PS__M_KEY[$PS__HIT]}" = "$signs_t" ] && [ "${PS__M_FIRST[$PS__HIT]}" -gt "$1" ]; then signs_reads=$((signs_reads + 1)); fi
      signs_n=$((signs_n + 1))
    done
    trap - DEBUG
    ps__held 'echo topic,,,,,,,,,,,,'; signs_none=$?
    ps__held "${signs_all[0]}"; signs_one=${PS__M_FIRST[$PS__HIT]}; ps__held "${signs_all[1]}"
    printf '%s %s %s %s %s %s' "$signs_recs" "$signs_reads" "$signs_none" "$signs_shared" "$((PS__M_FIRST[PS__HIT] - signs_one))" "${#PS__R_TEXT[@]}" > "$LONG/signs-$1.found"
  ) 9>> "$LONG/signs-$1"
  wc -c < "$LONG/signs-$1" | tr -d ' '
}
signs_few_count=400
signs_many_count=$((signs_few_count * 2))
signs_few="$(signs_steps "$signs_few_count")"
signs_many="$(signs_steps "$signs_many_count")"
# Each line found at its own place as a record and as a reading of its own, a text no reading
# holds found nowhere, every line under one number, and the first line's reading the one kept
# just before the second line's, which is where the first of its two stands.
if [ "$(cat "$LONG/signs-$signs_many_count.found")" = "$signs_many_count $signs_many_count 1 1 1 $((signs_many_count * 2 + 2))" ]; then pass
else fail "control: of $signs_many_count lines that differ only in their signs, those found at their own place as a record and as a reading, the answer for a text no reading holds, whether they share one number, how far the first line's reading stands before the second's, and the records kept were [$(cat "$LONG/signs-$signs_many_count.found")], not [$signs_many_count $signs_many_count 1 1 1 $((signs_many_count * 2 + 2))]"; fi
if [ "$signs_few" -gt "$((signs_few_count * 6))" ]; then pass
else fail "control: looking up $signs_few_count lines counted $signs_few commands run, too few to be the lookups, so the trap counted nothing"; fi
if [ "$((signs_many * 2))" -le "$((signs_few * 5))" ]; then pass
else fail "looking up each of $signs_many_count lines that differ only in their signs cost $signs_many commands run where $signs_few_count cost $signs_few: more than two and a half times the work for twice the lines"; fi

# Who pays for the finer number those lines are then found by. One command written many times
# over never does: the first kept answers at once, so its number is never marked. Once a number
# is marked, a text kept afterwards is found whether it shares that number or only its length,
# and forgetting the readings forgets the marks and the lists by the finer number.
(
  fine_n=0; fine_all=()
  while [ "$fine_n" -lt 300 ]; do fine_all[$fine_n]="echo topic"; fine_n=$((fine_n + 1)); done
  ps__forget; ps__read "$(printf '%s\n' "${fine_all[@]}")" || :
  fine_ok=0
  for fine_t in "${fine_all[@]}"; do
    if ps__held "$fine_t" && ps__record_of "$fine_t" && [ "$PS__REC" -eq 0 ]; then fine_ok=$((fine_ok + 1)); fi
  done
  printf '%s %s' "$fine_ok" "${#PS__M_SPLIT[@]}" > "$LONG/fine.same"
  fine_n=0; fine_all=()
  while [ "$fine_n" -lt 200 ]; do
    fine_w=""; fine_b=0
    while [ "$fine_b" -lt 12 ]; do
      if [ "$(( (fine_n >> fine_b) & 1 ))" = 1 ]; then fine_w+="-"; else fine_w+="."; fi
      fine_b=$((fine_b + 1))
    done
    fine_all[$fine_n]="echo topic$fine_w"; fine_n=$((fine_n + 1))
  done
  ps__forget; ps__read "$(printf '%s\n' "${fine_all[@]}")" || :
  fine_before=${#PS__M_SPLIT[@]}
  ps__held "${fine_all[199]}"; fine_last=$?
  fine_marked=${#PS__M_SPLIT[@]}
  fine_later=0
  for fine_t in 'echo topic,,,,,,,,,,,,' 'echo other-.-.-.-.-.-.'; do
    ps__held "$fine_t" && fine_later=$((fine_later + 100))
    ps__read "$fine_t" || :
    if ps__held "$fine_t" && [ "${PS__M_KEY[$PS__HIT]}" = "$fine_t" ] && ps__record_of "$fine_t" && [ "${PS__R_TEXT[$PS__REC]}" = "$fine_t" ]; then fine_later=$((fine_later + 1)); fi
  done
  fine_ok=0; fine_n=0
  for fine_t in "${fine_all[@]}"; do
    if ps__held "$fine_t" && [ "${PS__M_KEY[$PS__HIT]}" = "$fine_t" ] && ps__record_of "$fine_t" && [ "$PS__REC" -eq "$fine_n" ]; then fine_ok=$((fine_ok + 1)); fi
    fine_n=$((fine_n + 1))
  done
  # The lists by the finer number stand in the arrays of the lists by number (every array whose
  # name starts PS__M_AT_), so those are counted: held before the readings are forgotten, or the
  # count of none afterwards would say nothing.
  fine_held=0; [ "$(set | grep -c "^PS__M_AT_")" -eq 0 ] || fine_held=1
  ps__forget
  printf '%s %s %s %s %s %s %s' "$fine_before" "$fine_last" "$fine_marked" "$fine_later" "$fine_ok" "$fine_held" "${#PS__M_SPLIT[@]}$(set | grep -c "^PS__M_AT_")" > "$LONG/fine.signs"
)
if [ "$(cat "$LONG/fine.same")" = "300 0" ]; then pass
else fail "of 300 lines that are one command, those found at the first place it is kept at, and the numbers marked for a finer one, were [$(cat "$LONG/fine.same")], not [300 0]: one command written many times over pays for the finer number"; fi
if [ "$(cat "$LONG/fine.signs")" = "0 0 1 2 200 1 00" ]; then pass
else fail "for 200 lines that differ only in their signs: the numbers marked before any lookup, the answer for the last line, the numbers marked after it, the two texts kept afterwards and found (one of that number, one only of that length; 100 more for one found before it was kept), the lines found at their own place afterwards, whether an array of the lists was held before the readings were forgotten, and the marks and the arrays of the lists left once they are were [$(cat "$LONG/fine.signs")], not [0 0 1 2 200 1 00]"; fi

# Texts filed in one list are told apart only by the compare of the text itself, in each kind of
# list: by length, by number and by the finer number. These three texts share a length and both
# numbers (the finer number reads a text's signs in their order, whatever letters stand between
# them); two are kept and the third is not. Each kept one has to be found at its own place, the
# place a walk of everything kept finds it at, and the third nowhere: a lookup that took the
# first text filed for the one asked about would answer with another command's record.
(
  twin_a='echo topic-...........'; twin_b='echo topi-c...........'; twin_c='echo top-ic...........'
  ps__key2 "$twin_a"; twin_k=$PS__K; twin_k2=$PS__K2; twin_shared=0
  for twin_t in "$twin_b" "$twin_c"; do
    ps__key2 "$twin_t"
    if [ "$twin_t" != "$twin_a" ] && [ "${#twin_t}" -eq "${#twin_a}" ] && [ "$PS__K" = "$twin_k" ] && [ "$PS__K2" = "$twin_k2" ]; then twin_shared=$((twin_shared + 1)); fi
  done
  # Sets twin_out, in this shell so that what a lookup marks stays: how many of the four lookups
  # of the two kept texts find the text's own place, the two answers for the text not kept, and
  # how the lists of the texts' length then stand, the readings' and the records' (nothing for
  # lists by length, 1 for lists by number, 2 where a number's list was moved by the finer one).
  twin_asks() {
    local t k at right=0 none
    for t in "$twin_a" "$twin_b"; do
      at=""; k=0
      while [ "$k" -lt "${#PS__R_TEXT[@]}" ]; do if [ "${PS__R_TEXT[$k]}" = "$t" ]; then at=$k; break; fi; k=$((k + 1)); done
      if [ -n "$at" ] && ps__record_of "$t" && [ "$PS__REC" -eq "$at" ]; then right=$((right + 1)); fi
      at=""; k=0
      while [ "$k" -lt "${#PS__M_KEY[@]}" ]; do if [ "${PS__M_KEY[$k]}" = "$t" ]; then at=$k; break; fi; k=$((k + 1)); done
      if [ -n "$at" ] && ps__held "$t" && [ "$PS__HIT" -eq "$at" ]; then right=$((right + 1)); fi
    done
    ps__record_of "$twin_c"; none="$?"; ps__held "$twin_c"; none+="$?"
    twin_out="$right $none ${PS__M_KEYED[$(( ${#twin_a} * 2 ))]-},${PS__M_KEYED[$(( ${#twin_a} * 2 + 1 ))]-}"
  }
  # By length: the two are all that is kept of their length.
  ps__forget; ps__read "$(printf '%s\n' "$twin_a" "$twin_b")" || :
  twin_asks; twin_len="$twin_out"
  # By number: among many lines of their length whose letters differ, so that the length's list
  # is moved into the lists by number and the two share a short one.
  twin_n=0; twin_all=()
  while [ "$twin_n" -lt 300 ]; do printf -v twin_t 'echo n%04d............' "$twin_n"; twin_all[$twin_n]="$twin_t"; twin_n=$((twin_n + 1)); done
  ps__forget; ps__read "$(printf '%s\n' "${twin_all[@]}" "$twin_a" "$twin_b")" || :
  twin_asks; twin_num="$twin_out ${#PS__M_SPLIT[@]}"
  # By the finer number: among many lines that differ from them only in their signs, so that the
  # number's long list is moved by the finer number at the first lookup of a text not filed first.
  twin_n=0; twin_all=()
  while [ "$twin_n" -lt 200 ]; do
    twin_w=""; twin_s=0
    while [ "$twin_s" -lt 12 ]; do
      if [ "$(( (twin_n >> twin_s) & 1 ))" = 1 ]; then twin_w+="-"; else twin_w+="."; fi
      twin_s=$((twin_s + 1))
    done
    twin_all[$twin_n]="echo topic$twin_w"; twin_n=$((twin_n + 1))
  done
  ps__forget; ps__read "$(printf '%s\n' "${twin_all[@]}" "$twin_b")" || :
  twin_asks; twin_fine="$twin_out ${#PS__M_SPLIT[@]}"
  printf '%s|%s|%s|%s' "$twin_shared" "$twin_len" "$twin_num" "$twin_fine" > "$LONG/twin.found"
)
if [ "$(cat "$LONG/twin.found")" = "2|4 11 ,|4 11 1,1 0|4 11 2,2 2" ]; then pass
else fail "of three texts that share a length and both numbers, two of them kept: how many of the other two share all three with the first, then for lists by length, by number and by the finer number, how many of the four lookups of the kept two (as a record and as a reading) found the text's own place, the answers for the text not kept (1 is not found), how the lists of that length were marked (readings, records), and the numbers marked for a finer one, were [$(cat "$LONG/twin.found")], not [2|4 11 ,|4 11 1,1 0|4 11 2,2 2]: a text was taken for another filed in the same list, or the texts were not filed in one list"; fi

echo "merge-script-route: a text is filed and found by its number without a walk of every number kept (#3772)"

# The lists by number stand at places of an array, and bash 3.2 walks an array from its head to
# read or to set one place. With every number in one array, each text filed and each text looked
# up costs a walk of them all: four times the walking for twice the texts. A walk is no command,
# so no count of commands run sees it. What is counted is what bounds it: the places held by the
# fullest array of those lists (every array whose name starts PS__M_AT), once commands of one
# length are kept, enough of them to be filed by number, with each still found at its own place
# as a record and at its own reading.
spread_count() {  # $1 = how many commands ; prints the places in the fullest array, in all of them, and the commands found
  (
    spread_n=0; spread_all=()
    while [ "$spread_n" -lt "$1" ]; do
      printf -v spread_text 'git push origin topic-%05d' "$spread_n"
      spread_all[$spread_n]="$spread_text"; spread_n=$((spread_n + 1))
    done
    ps__forget; ps__read "$(printf '%s\n' "${spread_all[@]}")" || :
    spread_most=0; spread_sum=0
    for spread_name in "${!PS__M_AT@}"; do
      eval "spread_one=\${#${spread_name}[@]}"
      spread_sum=$((spread_sum + spread_one))
      [ "$spread_one" -le "$spread_most" ] || spread_most=$spread_one
    done
    spread_n=0; spread_right=0
    for spread_text in "${spread_all[@]}"; do
      if ps__record_of "$spread_text" && [ "$PS__REC" -eq "$spread_n" ] && ps__held "$spread_text" \
        && [ "${PS__M_KEY[$PS__HIT]}" = "$spread_text" ] && [ "${PS__M_FIRST[$PS__HIT]}" -ge "$1" ]; then spread_right=$((spread_right + 1)); fi
      spread_n=$((spread_n + 1))
    done
    ps__held 'a command no reading holds'; spread_none=$?
    ps__forget
    printf '%s %s %s %s %s' "$spread_most" "$spread_sum" "$spread_right" "$spread_none" "$(set | grep -c '^PS__M_AT_')"
  )
}
spread_texts=800
read -r spread_most spread_sum spread_right spread_none spread_left <<< "$(spread_count "$spread_texts")"
# Each command found at its own place both ways, a text no reading holds found nowhere, and no
# array of the lists left once the readings are forgotten.
if [ "$spread_right $spread_none $spread_left" = "$spread_texts 1 0" ]; then pass
else fail "control: of $spread_texts commands of one length, those found at their own place as a record and at their own reading, the answer for a text no reading holds, and the arrays of lists by number left once the readings are forgotten were [$spread_right $spread_none $spread_left], not [$spread_texts 1 0]"; fi
# Every command has a list as a record and one as a reading, so fewer lists than commands means
# the arrays counted are not the ones the lists are kept in, and the row below holds nothing.
if [ "$spread_sum" -ge "$spread_texts" ]; then pass
else fail "control: $spread_texts commands of one length left $spread_sum lists by number in the arrays whose names start PS__M_AT, fewer than the commands, so the lists are kept somewhere this row does not count"; fi
if [ "$((spread_most * 20))" -le "$spread_sum" ]; then pass
else fail "of the $spread_sum lists by number kept for $spread_texts commands of one length, one array holds $spread_most: more than a twentieth, so filing or finding a text walks a share of every number kept, and twice the commands costs more than twice the walking"; fi

# The commands read several to a start are kept as the reading each gets read alone, field for
# field, so no answer can differ by which way a command was read. Every shape the store tells
# apart: a plain command, one holding a substitution, a push with one, a quote that never closes
# (the crude cut), nothing, blanks, a wrapper, words that hold the separator once the shell has
# read them, a command written twice, letters outside ASCII, and a here document.
each_texts=('git push origin topic' 'out="$(answer "$gate" "git push origin topic-1")"'
  'git push origin "$(git branch --show-current)"' "echo 'never closed && git push" '' '   '
  "bash -c 'cd repo && git push origin topic'" "printf \$'a\\x1eb\\x1ec' \"\$(date)\" && git push"
  'out="$(answer "$gate" "git push origin topic-1")"' "$(printf 'echo "caf\303\251 $(date)" && git push')"
  $'cat <<EOF\ngit push $(date)\nEOF\ngit push origin topic')
each_dump() {  # $1 = command ; prints the reading this shell holds of it, or makes
  local rc i end
  ps__read "$1"; rc=$?
  printf 'rc=%s' "$rc"
  [ "$rc" -ne 1 ] || return 0
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    printf '\x1e%s\x1c%s\x1c%s\x1c%s\x1c%s\x1c%s\x1c%s\x1c%s\x1c%s' "${PS__R_DIR[$i]}" "${PS__R_TEXT[$i]}" "${PS__R_WORDS[$i]}" \
      "${PS__R_GITDIR[$i]}" "${PS__R_CMD[$i]}" "${PS__R_ASSIGNS[$i]}" "${PS__R_TOOL[$i]}" "${PS__R_WRAP[$i]}" "${PS__R_AT[$i]-not kept}"
    i=$((i + 1))
  done
}
each_compare() {  # $1 = a name for the files, the rest = commands ; the dumps and the counts of starts, in files
  local name="$1" t n=0
  shift
  (
    PATH="$LONG/bin:$PATH"
    for t in "$@"; do ps__forget; each_dump "$t" > "$LONG/$name.alone.$n"; n=$((n + 1)); done
    ps__forget; : > "$LONG/starts"
    if declare -F ps__read_each >/dev/null; then ps__read_each "$@"; fi
    grep -c start "$LONG/starts" > "$LONG/$name.starts-each"
    : > "$LONG/starts"; n=0
    for t in "$@"; do each_dump "$t" > "$LONG/$name.each.$n"; n=$((n + 1)); done
    grep -c start "$LONG/starts" > "$LONG/$name.starts-after"
  )
}
each_compare whole "${each_texts[@]}"
each_n=0
while [ "$each_n" -lt "${#each_texts[@]}" ]; do
  if [ -s "$LONG/whole.alone.$each_n" ] && cmp -s "$LONG/whole.alone.$each_n" "$LONG/whole.each.$each_n"; then pass
  else fail "command $each_n read among several to a start is kept as another reading than the one it gets read alone: [$(tr '\034\035\036\037' '~^|,' < "$LONG/whole.each.$each_n")] where alone gives [$(tr '\034\035\036\037' '~^|,' < "$LONG/whole.alone.$each_n")]"; fi
  each_n=$((each_n + 1))
done
if [ "$each_n" -eq 11 ]; then pass; else fail "control: $each_n commands were compared, not the 11 written"; fi
if grep -q '^rc=3' "$LONG/whole.alone.3" && grep -q '^rc=0' "$LONG/whole.alone.0"; then pass
else fail "control: the commands compared do not hold both a reading that can be trusted and one from the crude cut"; fi
if [ "$(cat "$LONG/whole.starts-each")" = 1 ]; then pass
else fail "the commands handed over together were read with $(cat "$LONG/whole.starts-each") starts of the word reader, not one"; fi
if [ "$(cat "$LONG/whole.starts-after")" = 0 ]; then pass
else fail "after the commands were read together, asking about each started the word reader $(cat "$LONG/whole.starts-after") times, so a reading was not kept"; fi
# A command that holds the separator itself cannot be told from the next, so nothing of that
# start is kept, and each command is read alone as it always was.
each_compare cut $'echo a\x1eb "$(date)"' 'git push origin "$(date)"'
if cmp -s "$LONG/cut.alone.0" "$LONG/cut.each.0" && cmp -s "$LONG/cut.alone.1" "$LONG/cut.each.1" && [ -s "$LONG/cut.alone.1" ]; then pass
else fail "a command handed over beside one that holds the separator was kept as another reading than the one it gets read alone"; fi
if [ "$(cat "$LONG/cut.starts-after")" = 2 ]; then pass
else fail "after a start whose commands could not be told apart, asking about the two commands started the word reader $(cat "$LONG/cut.starts-after") times, not once for each"; fi
# The reader prints nothing for a command that is only a comment, which ps__read takes for no
# reading of a command holding words. Read among several, it is kept as no reading either.
each_compare note '# only a comment that names git push "$(date)"' 'git push origin "$(date)"'
if grep -q '^rc=1$' "$LONG/note.alone.0" && cmp -s "$LONG/note.alone.0" "$LONG/note.each.0" && cmp -s "$LONG/note.alone.1" "$LONG/note.each.1"; then pass
else fail "a command that is only a comment, read among several to a start, was kept as a reading ([$(tr '\034\035\036\037' '~^|,' < "$LONG/note.each.0")]) where read alone it is none ([$(tr '\034\035\036\037' '~^|,' < "$LONG/note.alone.0")])"; fi
# Two commands the store files under one number are still two readings. The number is worked
# out from the letters and digits of a text, so two commands that differ only in a sign between
# their words share it; and from the two ends of a long text, so two that differ only in the
# middle share it too. Each is read with a start of its own, keeps its own reading, and is found
# again with no start. The store files a text by its number only once many of its length are
# kept, so the bound on a list by length is set to nothing here and every text is filed that way.
key_pad="$(printf '%0150d' 0)"
key_texts=('git push origin topic && echo done' 'git push origin topic || echo done'
  "echo $key_pad; git push origin main; echo $key_pad" "echo $key_pad; git push origin side; echo $key_pad")
(
  PATH="$LONG/bin:$PATH"
  PS__M_LIST=0
  ps__forget; : > "$LONG/starts"; : > "$LONG/key.numbers"
  key_n=0
  for key_t in "${key_texts[@]}"; do
    ps__key "$key_t"; printf '%s\n' "$PS__K" >> "$LONG/key.numbers"
    each_dump "$key_t" > "$LONG/key.first.$key_n"; key_n=$((key_n + 1))
  done
  grep -c start "$LONG/starts" > "$LONG/key.starts-first"
  : > "$LONG/starts"; key_n=0
  for key_t in "${key_texts[@]}"; do each_dump "$key_t" > "$LONG/key.again.$key_n"; key_n=$((key_n + 1)); done
  grep -c start "$LONG/starts" > "$LONG/key.starts-again"
)
if [ "$(sed -n 1p "$LONG/key.numbers")" = "$(sed -n 2p "$LONG/key.numbers")" ] && [ "$(sed -n 3p "$LONG/key.numbers")" = "$(sed -n 4p "$LONG/key.numbers")" ] \
  && [ "$(sed -n 1p "$LONG/key.numbers")" != "$(sed -n 3p "$LONG/key.numbers")" ] && [ "$(grep -c '^[0-9][0-9]*$' "$LONG/key.numbers")" = 4 ]; then pass
else fail "control: the two pairs of commands are not each filed under one number ($(tr '\n' ' ' < "$LONG/key.numbers")), so the rows below hold nothing"; fi
if [ "$(cat "$LONG/key.starts-first")" = 4 ]; then pass
else fail "four commands filed under two numbers were read with $(cat "$LONG/key.starts-first") starts of the word reader, not one for each: one was answered with another's reading"; fi
if [ "$(cat "$LONG/key.starts-again")" = 0 ]; then pass
else fail "asked again, the four commands started the word reader $(cat "$LONG/key.starts-again") times: a reading filed beside another's was not found"; fi
key_holds=('git push origin topic' 'git push origin topic' 'git push origin main' 'git push origin side')
key_n=0
while [ "$key_n" -lt 4 ]; do
  if grep -q '^rc=0' "$LONG/key.first.$key_n" && cmp -s "$LONG/key.first.$key_n" "$LONG/key.again.$key_n" \
    && holds "$(tr '\034\035\036\037' '~^|,' < "$LONG/key.again.$key_n")" "${key_holds[$key_n]}"; then pass
  else fail "command $key_n, filed under a number another command shares, was answered with a reading that is not its own: [$(tr '\034\035\036\037' '~^|,' < "$LONG/key.again.$key_n" | cut -c1-200)]"; fi
  key_n=$((key_n + 1))
done
# A text's number is the same whoever asks and whatever was asked before, letters outside ASCII
# included, or a reading kept would not be found again.
(
  ps__key "$(printf 'echo "caf\303\251" && git push')"; printf '%s\n' "$PS__K" > "$LONG/key.same"
  ps__key 'another text'; ps__key ''; printf '%s\n' "$PS__K" >> "$LONG/key.same"
  ps__key "$(printf 'echo "caf\303\251" && git push')"; printf '%s\n' "$PS__K" >> "$LONG/key.same"
  LC_ALL=C; ps__key 'another text'; ps__key "$(printf 'echo "caf\303\251" && git push')"; printf '%s\n' "$PS__K" >> "$LONG/key.same"
  ps__key 'git push origin topic-1'; printf '%s\n' "$PS__K" >> "$LONG/key.same"
  ps__key 'git push origin topic-2'; printf '%s\n' "$PS__K" >> "$LONG/key.same"
)
if [ "$(sed -n 1p "$LONG/key.same")" = "$(sed -n 3p "$LONG/key.same")" ] && [ "$(sed -n 1p "$LONG/key.same")" = "$(sed -n 4p "$LONG/key.same")" ] \
  && [ "$(sed -n 2p "$LONG/key.same")" = 0 ] && [ "$(sed -n 1p "$LONG/key.same")" != 0 ]; then pass
else fail "one text was filed under different numbers from one asking to the next, or no text at all is not filed under 0: $(tr '\n' ' ' < "$LONG/key.same")"; fi
if [ "$(sed -n 5p "$LONG/key.same")" != "$(sed -n 6p "$LONG/key.same")" ] && [ -n "$(sed -n 6p "$LONG/key.same")" ]; then pass
else fail "two commands of one length that differ in a letter, asked about one after the other, were given one number ($(sed -n 5p "$LONG/key.same")): the second took the first's"; fi

# The reader's own answer for several commands is the answers its read mode gives one at a time.
each_want=""; each_head=""
for each_t in "${each_texts[@]}"; do
  each_one="$(printf '%s' "$each_t" | python3 "$HOOK_DIR/lib/shell-words.py" read; printf '%s' "$?")"
  each_rc="${each_one: -1}"; each_one="${each_one%?}"
  each_cut="${each_one//[!$'\x1e']/}"
  each_head+="${each_head:+ }$each_rc:${#each_cut}"; each_want+="$each_one"
done
each_got="$(printf '%s\x1e' "${each_texts[@]}" | python3 "$HOOK_DIR/lib/shell-words.py" read-each "${#each_texts[@]}"; printf '%s' "$?")"
if [ "$each_got" = "$each_head"$'\x1e'"${each_want}0" ]; then pass
else fail "lib/shell-words.py read-each did not print, for 11 commands, the exit code and count of pieces of each ($each_head) and then what its read mode prints for each"; fi
each_got="$(printf '%s\x1e' 'git push' $'echo a\x1eb' | python3 "$HOOK_DIR/lib/shell-words.py" read-each 2; printf '%s' "$?")"
if [ "$each_got" = 65 ]; then pass
else fail "lib/shell-words.py read-each did not exit 65 printing nothing for two commands that arrive as three: [$(printf '%s' "$each_got" | tr '\034\035\036\037' '~^|,' | cut -c 1-120)]"; fi

# A command that stands alone in a longer text is kept as a reading of its own as well, so a
# question about that one command starts nothing. That reading is one record, in no directory of
# its own, with every field the command has inside the reading it came with: its words, its
# git -C folder, itself from its name on, its assignments, its tool and its wrapper.
alone_text=$'git push origin topic\nX=1 env A=b git -C /tmp/alone commit -m "a b"\nrtk gh pr view 7\necho "$(date)" && bash -c \'git push\'\ngit push origin topic'
(
  . "$HOOK_DIR/lib/merge-target.sh"
  ps__read "$alone_text" || :
  alone_whole=$PS__HIT; alone_n=0; alone_bad=""
  alone_i="${PS__M_FIRST[$alone_whole]}"; alone_end=$((alone_i + PS__M_COUNT[alone_whole]))
  while [ "$alone_i" -lt "$alone_end" ]; do
    if ps__held "${PS__R_TEXT[$alone_i]}" && [ "$PS__HIT" != "$alone_whole" ]; then
      alone_n=$((alone_n + 1)); alone_j="${PS__M_FIRST[$PS__HIT]}"
      [ "${PS__M_COUNT[$PS__HIT]}" = 1 ] && [ "${PS__M_RC[$PS__HIT]}" = 0 ] && [ "$alone_j" -ge "$alone_end" ] \
        && [ -z "${PS__R_DIR[$alone_j]}" ] && [ "${PS__R_TEXT[$alone_j]}" = "${PS__R_TEXT[$alone_i]}" ] \
        && [ "${PS__R_WORDS[$alone_j]}" = "${PS__R_WORDS[$alone_i]}" ] && [ "${PS__R_GITDIR[$alone_j]}" = "${PS__R_GITDIR[$alone_i]}" ] \
        && [ "${PS__R_CMD[$alone_j]}" = "${PS__R_CMD[$alone_i]}" ] && [ "${PS__R_ASSIGNS[$alone_j]}" = "${PS__R_ASSIGNS[$alone_i]}" ] \
        && [ "${PS__R_TOOL[$alone_j]}" = "${PS__R_TOOL[$alone_i]}" ] && [ "${PS__R_WRAP[$alone_j]}" = "${PS__R_WRAP[$alone_i]}" ] \
        && [ "${PS__R_AT[$alone_j]-not copied}" = "${PS__R_AT[$alone_i]-not kept}" ] \
        || alone_bad="$alone_bad ${PS__R_TEXT[$alone_i]} |"
      PS__HIT=$alone_whole
    fi
    alone_i=$((alone_i + 1))
  done
  printf '%s' "$alone_n" > "$LONG/alone.n"; printf '%s' "$alone_bad" > "$LONG/alone.bad"
  [ -n "${PS__R_ASSIGNS[$((alone_end - PS__M_COUNT[alone_whole] + 1))]}" ] && [ -n "${PS__R_GITDIR[$((alone_end - PS__M_COUNT[alone_whole] + 1))]}" ]
  printf '%s' "$?" > "$LONG/alone.filled"
)
if [ "$(cat "$LONG/alone.n")" -ge 3 ] && [ "$(cat "$LONG/alone.filled")" = 0 ]; then pass
else fail "control: a text of five lines kept $(cat "$LONG/alone.n") of its commands as readings of their own, fewer than 3, or its second command has no assignment and no git -C folder to tell fields apart by, so the row below compares too little"; fi
if [ -z "$(cat "$LONG/alone.bad")" ]; then pass
else fail "a command kept as a reading of its own does not hold the fields it has in the reading it came with:$(cat "$LONG/alone.bad")"; fi

echo "merge-script-route: a long script is not copied once for each command it holds (#3772)"

# The bash 3.2 this Mac runs copies a function's arguments each time that function calls
# another, so a function that holds a whole script as an argument and calls one for each of the
# script's commands copies the script once a command: four times the bytes for twice the lines.
# Counted for the gate's whole question, by a DEBUG trap that notes what the function it is in
# holds as arguments and, each time a command runs one function deeper than the one before it
# in the same shell, writes those bytes in units of 256. The script holds the two shapes the
# walks differ for, a push written out and a push inside a substitution, on alternate lines.
args_trap='args_now="$*"; if [ "${#FUNCNAME[@]}" -gt "$args_depth" ] && [ "$BASH_SUBSHELL" -eq "$args_shell" ]; then printf "%*s" "$((args_held / 256))" "" >&9; fi; args_depth=${#FUNCNAME[@]}; args_shell=$BASH_SUBSHELL; args_held=${#args_now}'
args_callee() { :; }
args_caller() { args_callee; }
args_steps() {  # $1 = how many lines, or known for the control ; prints the units written
  local n=0
  if [ "$1" != known ]; then
    while [ "$n" -lt "$1" ]; do
      printf 'git push origin topic-%05d\n' "$n"
      printf 'out="$(answer "$gate" "git push origin topic-%05d")"\n' "$((n + 1))"
      n=$((n + 2))
    done > "$COST/repo/scripts/args-$1.sh"
  fi
  : > "$LONG/args-$1"
  (
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
    args_rc=0; args_depth=${#FUNCNAME[@]}; args_shell=$BASH_SUBSHELL; args_held=0
    args_known="$(printf '%2560s' '')"
    set -T; trap "$args_trap" DEBUG
    if [ "$1" = known ]; then args_caller "$args_known"
    else mt_is_pr_merge "bash scripts/args-$1.sh" "$COST/repo" || args_rc=$?; fi
    trap - DEBUG
    printf '%s' "$args_rc" > "$LONG/args-$1.rc"
  ) 9>> "$LONG/args-$1"
  wc -c < "$LONG/args-$1" | tr -d ' '
}
args_few_lines=150
args_many_lines=$((args_few_lines * 2))
args_known_units="$(args_steps known)"
args_few="$(args_steps "$args_few_lines")"
args_many="$(args_steps "$args_many_lines")"
if [ "$args_known_units" -eq 10 ]; then pass
else fail "control: one call made from a function holding 2560 bytes of arguments was counted as $args_known_units units of 256 bytes, not 10, so the trap does not count what a caller holds"; fi
if [ "$(cat "$LONG/args-$args_few_lines.rc")$(cat "$LONG/args-$args_many_lines.rc")" = 11 ]; then pass
else fail "control: the scripts of $args_few_lines and $args_many_lines lines that push topic branches were not both read as no merge (rc $(cat "$LONG/args-$args_few_lines.rc") and $(cat "$LONG/args-$args_many_lines.rc")), so the counts below are not of their reading"; fi
if [ "$args_few" -gt 0 ]; then pass
else fail "control: asking about a script of $args_few_lines lines counted no call made from a function holding 256 bytes or more of arguments, so the row below compares nothing"; fi
if [ "$((args_many * 2))" -le "$((args_few * 5))" ]; then pass
else fail "asking about a script of $args_many_lines lines copied $args_many units of 256 bytes of arguments for the functions it called where one of $args_few_lines lines copied $args_few: more than two and a half times the bytes for twice the lines, so the script is copied once for each command it holds"; fi

echo "merge-script-route: a script twice as long costs about twice the processor time to read (#3772)"

# Processor time, where the rows above count work: what one command costs can grow with what is
# already kept while the count of commands stays in step with the lines, and only a clock sees
# that. The clock is the shell's own, the user and system time of a subshell and of everything it
# started and waited for (the times builtin), so a loaded machine's waiting is not in it. Each
# size is taken three times, the sizes in turn so both see the same load, and the medians are
# compared.
cpu_ms() {  # $1 = a file ; writes the milliseconds of processor time this shell and its children have used
  local u s cu cs t r ms=0
  # In this shell, never a substitution or a pipe: a subshell would print its own times.
  times > "$1.times"
  { read -r u s; read -r cu cs; } < "$1.times"
  for t in "$u" "$s" "$cu" "$cs"; do
    r="${t#*m}"; r="${r%s}"
    ms=$((ms + 10#${t%%m*} * 60000 + 10#${r%%[.,]*} * 1000 + 10#${r#*[.,]}))
  done
  printf '%s' "$ms" > "$1"
}
median_of() {  # $@ = numbers ; prints the middle one
  local one
  local -a sorted=()
  while IFS= read -r one; do sorted[${#sorted[@]}]="$one"; done <<< "$(printf '%s\n' "$@" | sort -n)"
  printf '%s\n' "${sorted[$(( ($# - 1) / 2 ))]}"
}

# Keeping one reading (ps__read), for the suite's own shape. The whole of a gate's question is too
# slow to ask of a script long enough to show this, so the keeping is timed alone, where the cost
# was: every record of a reading is kept in lists that hold every record kept before it, and a
# list that is walked for each record added costs four times as much for twice the lines.
# The bound stands between what a store that keeps in step with the lines costs for twice the
# lines and what one that walks its lists does, clear of the spread of both on a loaded machine.
keep_lines() {  # $1 = how many lines ; prints a script of the suite's shape
  local n=0
  while [ "$n" -lt "$1" ]; do
    printf 'out="$(answer "$gate" "git push origin topic-%05d")"\n' "$n"
    n=$((n + 1))
  done
  printf 'git push origin topic\n'
}
keep_cost() {  # $1 = the text ; prints the processor milliseconds one keeping of it cost
  (
    ps__forget
    ps__read "$1"; printf '%s %s' "$?" "${#PS__R_TEXT[@]}" > "$LONG/keep-cost.read"
    cpu_ms "$LONG/keep-cost.ms"
  )
  cat "$LONG/keep-cost.ms"
}
keep_few_lines=2000
keep_many_lines=$((keep_few_lines * 2))
# Prints the row's medians and their ratio as a SUITE-NOTE, which the runner shows on a pass as on
# a fail, so the spread of the ratio on CI can be read from passing runs too (#5043). Returns 0
# when the larger script cost no more than 2.4 times the smaller; the line only reports, rounded.
keep_verdict() {  # $1 = the median of the larger script, $2 = of the smaller, in ms
  local r=$((($1 * 200 / $2 + 1) / 2))
  printf 'SUITE-NOTE cpu-ratio %s/%s: %s.%02d (limit 2.4, medians %s %s)\n' \
    "$keep_many_lines" "$keep_few_lines" "$((r / 100))" "$((r % 100))" "$1" "$2"
  [ "$(($1 * 10))" -le "$(($2 * 24))" ]
}
# The verdict's line, read on two forced pairs of medians, one each side of the limit: the line
# says the ratio and both medians whichever way the row goes, and only the side decides.
verdict_line="$(keep_verdict 2500 1000)"; verdict_rc=$?
if [ "$verdict_rc" -ne 0 ] && [ "$verdict_line" = "SUITE-NOTE cpu-ratio $keep_many_lines/$keep_few_lines: 2.50 (limit 2.4, medians 2500 1000)" ]; then pass
else fail "control: medians of 2500 and 1000 ms gave exit $verdict_rc and the line [$verdict_line], not a fail with the line naming 2.50 and both medians"; fi
verdict_line="$(keep_verdict 2000 1000)"; verdict_rc=$?
if [ "$verdict_rc" -eq 0 ] && [ "$verdict_line" = "SUITE-NOTE cpu-ratio $keep_many_lines/$keep_few_lines: 2.00 (limit 2.4, medians 2000 1000)" ]; then pass
else fail "control: medians of 2000 and 1000 ms gave exit $verdict_rc and the line [$verdict_line], not a pass with the line naming 2.00 and both medians"; fi
keep_few_text="$(keep_lines "$keep_few_lines")"
keep_many_text="$(keep_lines "$keep_many_lines")"
keep_few_all=(); keep_many_all=()
for keep_sample in 1 2 3; do
  keep_few_all[${#keep_few_all[@]}]="$(keep_cost "$keep_few_text")"
  keep_many_all[${#keep_many_all[@]}]="$(keep_cost "$keep_many_text")"
done
keep_few="$(median_of "${keep_few_all[@]}")"
keep_many="$(median_of "${keep_many_all[@]}")"
read -r keep_rc keep_records < "$LONG/keep-cost.read"
if [ "$keep_rc" = 0 ] && [ "$keep_records" -gt "$keep_many_lines" ]; then pass
else fail "control: reading a script of $keep_many_lines lines gave exit $keep_rc and $keep_records records, so the times below are not of its keeping"; fi
if [ "$keep_few" -gt 100 ]; then pass
else fail "control: keeping a reading of $keep_few_lines lines measured $keep_few ms of processor time, too little to be the keeping, so the clock read nothing"; fi
if keep_verdict "$keep_many" "$keep_few"; then pass
else fail "keeping one reading of a script of $keep_many_lines lines cost $keep_many ms of processor time where one of $keep_few_lines lines cost $keep_few (medians of ${keep_many_all[*]} and ${keep_few_all[*]}): more than 2.4 times the cost for twice the lines"; fi

script_route_result
