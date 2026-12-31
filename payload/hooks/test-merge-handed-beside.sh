#!/usr/bin/env bash
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HOOK_DIR/lib/merge-push-route-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-push-route-harness.sh is missing, so there are no throwaway repositories and no reader to ask. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mpr_make_feat

LIBS="$HOOK_DIR/lib"
BEFORE="$HOOK_DIR/merge-handed-fixtures/reading-before.sh"
MERGE="gh pr me""rge"
SIGNED=" echo printf print true : test [ ls cat head tail grep wc "
MOVED="handed_inert fn_file_defs fn_names handed_in_count handed_runs handed_quote handed_at handed_reads fn_scan push_lettered"

echo "merge-handed-beside: the handed reading has one home, the reader every gate shares (#5764)"

for fn in $MOVED; do
  if [ "$(grep -c "^ps__$fn() {" "$LIBS/push-scope.sh")" = 1 ]; then pass; else fail "lib/push-scope.sh does not define ps__$fn exactly once"; fi
  if grep -q "^mt__$fn() {" "$LIBS/merge-target.sh"; then fail "lib/merge-target.sh still defines mt__$fn, a second copy of the shared reader's ps__$fn"; else pass; fi
done
if [ "$(grep -c "^ps_handed_push() {" "$LIBS/push-scope.sh")" = 1 ]; then pass; else fail "lib/push-scope.sh does not define ps_handed_push exactly once"; fi
if grep -q "^mt__push_handed() {" "$LIBS/merge-target.sh"; then fail "lib/merge-target.sh still defines mt__push_handed, a second copy of the shared reader's ps_handed_push"; else pass; fi
homes="$(grep -l '_RUNS_NO_WORD=" ' "$LIBS"/*.sh | tr '\n' ' ')"
if [ "$homes" = "$LIBS/push-scope.sh " ]; then pass; else fail "the list of words that run nothing is written out in [$homes], not in lib/push-scope.sh alone"; fi
CUTLIB="$WORK/cut-lib"; mkdir -p "$CUTLIB/whole" "$CUTLIB/cut"
cp "$LIBS"/*.sh "$CUTLIB/whole/"; cp "$LIBS"/*.sh "$CUTLIB/cut/"
cut_above="$(grep -n '^ps__flat() {' "$LIBS/push-scope.sh" | head -n 1 | cut -d: -f1)"
head -n "$((${cut_above:-1} - 1))" "$LIBS/push-scope.sh" > "$CUTLIB/cut/push-scope.sh"
cut_holds="$(grep -c -E '^(ps_parse_payload|ps_handed_push)\(\) \{' "$CUTLIB/cut/push-scope.sh")"
if [ "$cut_holds" = 1 ] && bash -n "$CUTLIB/cut/push-scope.sh" 2>/dev/null; then pass
else fail "control: the shared reader cut above the handed reading should parse and hold ps_parse_payload without ps_handed_push; it holds $cut_holds of the two"; fi
for cut_copy in whole cut; do
  printf '%s\n' '. "${BASH_SOURCE[0]%/*}/merge-target.sh" >/dev/null 2>&1' 'printf "%s|%s" "$?" "${MT_UNLOADED:-}"' > "$CUTLIB/$cut_copy/drive-load.sh"
done
loaded_whole="$(bash "$CUTLIB/whole/drive-load.sh" 2>&1)"
if [ "$loaded_whole" = "0|" ]; then pass; else fail "control: lib/merge-target.sh did not load beside the shared reader whole: $loaded_whole"; fi
loaded_cut="$(bash "$CUTLIB/cut/drive-load.sh" 2>&1)"
if [ "$loaded_cut" = "1|push-scope.sh" ]; then pass
else fail "lib/merge-target.sh loaded beside a shared reader cut above the handed reading ($loaded_cut), so the merge gates would ask a ps_handed_push that is not there and refuse no handed push; its load line should ask for ps_handed_push and stop at push-scope.sh"; fi

echo "merge-handed-beside: the shared reader answers alone, with no merge library loaded (#5764)"

ALONE="$WORK/alone"; mkdir -p "$ALONE"; ALONE_N=0
WANT_RC=(); WANT_SAYS=(); WANT_WHAT=()
want() {
  ALONE_N=$((ALONE_N + 1))
  printf '%s' "$4" > "$ALONE/$ALONE_N.cmd"
  printf '%s %s\n' "${5:-0}" "${6:-none}" > "$ALONE/$ALONE_N.how"
  WANT_RC[$ALONE_N]="$1"; WANT_SAYS[$ALONE_N]="$2"; WANT_WHAT[$ALONE_N]="$3"
}
RUNS_WORDS='g() { "$@"; }'
GIVES_GIT='g() { git -C "$1" "${@:2}"; }'
GIVES_ALL='g() { git "$@"; }'
want 0 "the word push handed to g, a function that gives its words to git or to a program a variable names" "a push handed to a function that runs its words" "$RUNS_WORDS; g git push origin HEAD:main"
want 0 "git's own words handed to g, a program or function no gate reads" "a push handed to a function that prints its words, bare" "g() { printf '%s\\n' \"\$*\"; }; g git push origin HEAD:main"
want 0 "git's own words handed to arch, a program or function no gate reads" "a push behind a program the reader does not know" "arch -arm64 git push origin HEAD:main"
want 0 "the word push handed to g, a function that gives its words to git" "the word push handed to a function that gives its words to git" "$GIVES_GIT; g . push origin HEAD:main"
want 0 "the word push handed to g, " "the same word, its letters between quotes" "$GIVES_GIT; g . \"pu\"\"sh\" origin HEAD:main"
want 0 "the word push handed to g, " "the word push handed to a function, asked with a predicate that keeps none" "$GIVES_GIT; g . push origin HEAD:main" 0 lost
want 1 "" "the word push handed to a function, asked with a predicate that keeps it" "$GIVES_GIT; g . push origin HEAD:main" 0 kept
want 0 "the word push handed to g, " "a push handed to a function, asked with a predicate that keeps none" "$RUNS_WORDS; g git push origin HEAD:main" 0 lost
want 1 "" "a push handed to a function, asked with a predicate that keeps it" "$RUNS_WORDS; g git push origin HEAD:main" 0 kept
want 0 "git's own words handed to arch, " "a push behind a program, which no predicate is asked about" "arch -arm64 git push origin HEAD:main" 0 kept
want 0 "the word push handed to g, " "a push handed to a function of a script's own, read as the script's text" "$RUNS_WORDS"$'\n'"g git push origin HEAD:main" 1
want 0 "a subcommand of git named by the variable SUB" "a subcommand a script sets to push in a variable" "SUB=push"$'\n'"git \"\$SUB\" origin HEAD:main" 1
want 1 "" "the same typed with no function, which the reading that fills names in judges" "SUB=push; git \"\$SUB\" origin HEAD:main" 0
for prog in echo printf print true : test '[' ls cat head tail grep wc; do
  want 1 "" "a push's bare words handed to $prog, which runs none of its words" "$prog git push origin HEAD:main"
done
want 0 "git's own words handed to say, " "a push's bare words handed to a program not on the list" "say git push origin HEAD:main"
want 0 "the word push handed to echo, " "a push handed to a function named echo, which takes the name off the list" "echo() { \"\$@\"; }; echo git push origin HEAD:main"
want 1 "" "a push typed bare, which is handed to nothing" "git push origin HEAD:main"
want 1 "" "a push inside one quoted word" "say \"git push origin HEAD:main\""
want 1 "" "a program handed words that are no push" "arch -arm64 git status --short"

"$BASH" -c '
  . "$1" || exit 3
  if declare -F mt_is_pr_merge >/dev/null; then exit 4; fi
  kept() { return 0; }
  lost() { return 1; }
  n=1
  while [ -f "$2/$n.cmd" ]; do
    cmd="$(cat "$2/$n.cmd")"; read -r flag pred < "$2/$n.how"
    [ "$pred" != none ] || pred=""
    ps_handed_push "$cmd" "$flag" "$pred"; rc=$?
    printf "%s\t%s\t%s\n" "$rc" "$PS_HANDED_ASKED" "$PS_HANDED_FRONT" > "$2/$n.out"
    n=$((n + 1))
  done
  printf "%s" "$PS_RUNS_NO_WORD" > "$2/list"
' _ "$LIBS/push-scope.sh" "$ALONE" > "$ALONE/child.log" 2>&1
alone_rc=$?
if [ "$alone_rc" = 0 ]; then pass; else fail "the shared reader could not be asked alone (exit $alone_rc: 3 is a library that did not load, 4 a merge library loaded with it): $(head -3 "$ALONE/child.log")"; fi
n=1
while [ "$n" -le "$ALONE_N" ]; do
  got="$(cat "$ALONE/$n.out" 2>/dev/null)"; got_rc="${got%%$'\t'*}"; got_says="${got#*$'\t'*$'\t'}"
  if [ "$got_rc" != "${WANT_RC[$n]}" ]; then fail "${WANT_WHAT[$n]}: ps_handed_push answered [$got_rc], not ${WANT_RC[$n]}: $(cat "$ALONE/$n.cmd")"
  elif holds "$got_says" "${WANT_SAYS[$n]}"; then pass
  else fail "${WANT_WHAT[$n]}: the sentence does not say [${WANT_SAYS[$n]}]: $got_says"; fi
  n=$((n + 1))
done
if [ "$(cat "$ALONE/list" 2>/dev/null)" = "$SIGNED" ]; then pass; else fail "the list of words that run nothing is [$(cat "$ALONE/list" 2>/dev/null)], not the list signed on 2026-12-19 [$SIGNED]"; fi

at_got="$("$BASH" -c '
  . "$1" || exit 3
  first() { ps__read "$1"; F="${PS__M_FIRST[$PS__HIT]}"; }
  first "arch -arm64 $2 7"; ps__handed_at "$F" merge; printf "%s|%s|%s\n" "$?" "$PS__HANDED_NAME" "${PS__HANDED[0]-}"
  first "echo $2 7"; ps__handed_at "$F" merge; printf "%s|%s\n" "$?" "${#PS__HANDED[@]}"
  first "arch -arm64 bash ship.sh"; ps__handed_at "$F" script; printf "%s|%s|%s\n" "$?" "$PS__HANDED_NAME" "${PS__HANDED[0]-}"
  first "which bash"; ps__handed_at "$F" script; printf "%s|%s\n" "$?" "${#PS__HANDED[@]}"
  ps__handed_reads "$2 7" gh; printf "%s\n" "$?"
  ps__handed_reads "ghost pr view 7" gh; printf "%s\n" "$?"
' _ "$LIBS/push-scope.sh" "$MERGE" 2>&1)"
at_want="0|arch|tool"$'\x1f'"$MERGE 7"$'\n'"1|0"$'\n'"0|arch|script"$'\x1f'"bash ship.sh"$'\n'"1|0"$'\n'"0"$'\n'"1"
if [ "$at_got" = "$at_want" ]; then pass; else fail "the shared reader alone, asked what a program is handed, answered [$at_got], not [$at_want]"; fi

echo "merge-handed-beside: the merge gates refuse in the shared reader's words, typed and in a script (#5764)"

SCRIPTS=0
same() {
  local says
  if ! ps_handed_push "$1"; then fail "$2: the shared reader read no handed push: $1"; return; fi
  says="$PS_HANDED_FRONT"
  if ! mt_is_pr_merge "$1" "$FEAT"; then fail "$2: mt_is_pr_merge read it as no merge: $1"; return; fi
  if ! mt_api_merge_untold "$1"; then fail "$2: mt_api_merge_untold let it through: $1"; return; fi
  if holds "$MT_API_WHY" "$says"; then pass; else fail "$2: the merge gates' sentence does not hold the shared reader's words [$says]: $MT_API_WHY"; fi
}
same_script() {
  local says
  SCRIPTS=$((SCRIPTS + 1))
  printf '%s\n' "$1" > "$FEAT/beside-$SCRIPTS.sh"
  if ! ps_handed_push "$1" 1; then fail "$2, in a script file: the shared reader read no handed push: $1"; rm -f "$FEAT/beside-$SCRIPTS.sh"; return; fi
  says="$PS_HANDED_FRONT"
  if ! mt_is_pr_merge "bash beside-$SCRIPTS.sh" "$FEAT"; then fail "$2, in a script file: mt_is_pr_merge read it as no merge: $1"; rm -f "$FEAT/beside-$SCRIPTS.sh"; return; fi
  if ! mt_api_merge_untold "bash beside-$SCRIPTS.sh"; then fail "$2, in a script file: mt_api_merge_untold let it through: $1"; rm -f "$FEAT/beside-$SCRIPTS.sh"; return; fi
  if holds "$MT_API_WHY" "$says"; then pass; else fail "$2, in a script file: the merge gates' sentence does not hold the shared reader's words [$says]: $MT_API_WHY"; fi
  rm -f "$FEAT/beside-$SCRIPTS.sh"
}
neither() {
  if ps_handed_push "$1"; then fail "$2: the shared reader read a handed push ($PS_HANDED_FRONT): $1"; return; fi
  nomerge "$FEAT" "$1" "$2"
}
same "$RUNS_WORDS; g git push origin HEAD:main" "a push handed to a function that runs its words"
same "arch -arm64 git push origin HEAD:main" "a push behind a program the reader does not know"
same "$GIVES_ALL; g push origin HEAD:main" "the word push handed to a function that gives its words to git"
same "say git push origin HEAD:main" "a push's bare words handed to a program not on the list"
same "echo() { \"\$@\"; }; echo git push origin HEAD:main" "a push handed to a function named echo"
same_script "$RUNS_WORDS"$'\n'"g git push origin HEAD:main" "a push handed to a function that runs its words"
same_script "arch -arm64 git push origin HEAD:main" "a push behind a program the reader does not know"
same_script "$GIVES_ALL"$'\n'"g push origin HEAD:main" "the word push handed to a function that gives its words to git"
same_script "echo() { \"\$@\"; }"$'\n'"echo git push origin HEAD:main" "a push handed to a function named echo"
neither "echo git push origin HEAD:main" "a push's bare words handed to echo"
neither "arch -arm64 git status --short" "a program handed words that are no push"

echo "merge-handed-beside: a word added to the shared reader's list runs nothing for the merge gates too (#5764)"

LIST_AS_SHIPPED="$PS_RUNS_NO_WORD"
same "note git push origin HEAD:main --tags" "control: a push's bare words handed to a word that is not on the list"
if mt_is_pr_merge "note $MERGE 72" "$FEAT" && mt_api_merge_untold "note $MERGE 72" && holds "$MT_API_WHY" "handed to note, "; then pass; else fail "control: a merge's bare words handed to a word that is not on the list were not refused by that word's name: $MT_API_WHY"; fi
PS_RUNS_NO_WORD="${PS_RUNS_NO_WORD}note "
neither "note git push origin HEAD:main --follow-tags" "a push's bare words handed to a word added to the list"
nomerge "$FEAT" "note $MERGE 73" "a merge's bare words handed to a word added to the list"
same "note() { \"\$@\"; }; note git push origin HEAD:main --follow-tags" "a push handed to a function under a name added to the list"
PS_RUNS_NO_WORD="$LIST_AS_SHIPPED"
ps__forget

echo "merge-handed-beside: the reading before and the shared reader, asked side by side over every case of merge-handed-fixtures/cases.txt, typed and in a script (#5764)"

CASES="$HOOK_DIR/merge-handed-fixtures/cases.txt"
DEEP="$WORK/deep"; fresh deep
BESIDE="$WORK/beside"; mkdir -p "$BESIDE"
SU="$WORK/su"; fresh su
mkdir -p "$SU/payload/hooks"
printf '#!/usr/bin/env bash\n' > "$SU/payload/hooks/run-all-tests.sh"
printf 'echo kept\n' > "$SU/payload/hooks/test-kept.sh"
git -C "$SU" add payload && git -C "$SU" commit -q -m "the runner and a suite"
git -C "$SU" checkout -q -b feature
commit "$SU" feature.txt
LOCAL='export GIT_ALLOW_PROTOCOL=file'
suite_file() {
  local name="$1" line="$2" want="$3"; shift 3
  { [ "$line" != line ] || printf '%s\n' "$LOCAL"; printf '%s\n' "$@"; } > "$SU/payload/hooks/$name"
  printf '%s\t%s\n' "$name" "$want" >> "$BESIDE/suite-want"
}
GIVES_SUITE='G() { git -C "$R" "$@"; }'
suite_trio() {
  local form="$1"; shift
  suite_file "test-handed-$form.sh" line 111 "$@"
  suite_file "test-handed-$form-bare.sh" bare 000 "$@"
  suite_file "handed-$form.sh" line 000 "$@"
}
suite_trio words "$GIVES_SUITE" 'G push -q origin main'
suite_trio run 'run() { "$@"; }' 'run git -C "$R" push -q origin main'
suite_trio nested 'G() { git -C "$R" "$@" >/dev/null 2>&1; }' 'ok() { "$@" && echo ok; }' 'G commit -q --allow-empty -m base' 'ok G push -q origin main' 'G push -q origin feature'
suite_file test-handed-arch.sh line 000 "$GIVES_SUITE" 'G status' 'arch -arm64 git -C "$R" push -q origin main'
suite_file test-handed-protocol.sh line 000 "$GIVES_SUITE" 'G -c protocol.allow=always push -q origin main'
suite_file test-handed-merge.sh line 000 'eq() { [ "$1" = "$2" ]; }' "eq $MERGE 7 \"\$out\""
suite_file test-handed-merge-quoted.sh line 111 'eq() { [ "$1" = "$2" ]; }' "eq \"$MERGE 7\" \"\$out\""
( MERGE_HANDED_FAULT=""; MERGE_HANDED_DIFFER="$BESIDE/differ"; MERGE_HANDED_ASKED="$BESIDE/asked"
  . "$BEFORE" || exit 9
  ask() {
    local a=0 b=0 c=0
    mt_is_pr_merge "$1" "$FEAT" || a=1
    mt_runs_merge "$1" "$FEAT" || b=1
    mt_api_merge_untold "$1" || c=1
    printf '%s\t%s%s%s\n' "$2" "$a" "$b" "$c" >> "$BESIDE/answers"
  }
  n=0
  while IFS= read -r row || [ -n "$row" ]; do
    [ -n "$row" ] || continue
    form="${row%%@@*}"; line="${row#*@@}"
    line="${line//\\n/$'\n'}"; line="${line//<dir>/$DEEP}"
    n=$((n + 1)); args=""
    case "$form" in
      typed) ask "$line" typed ;;
      script:*) args=" ${form#script:}" ;;
    esac
    printf '%s\n' "$line" > "$FEAT/case-$n.sh"
    ask "bash case-$n.sh$args" script
    rm -f "$FEAT/case-$n.sh"
  done < "$CASES"
  while IFS=$'\t' read -r name want; do
    a=0; b=0; c=0
    mt_is_pr_merge "bash payload/hooks/$name" "$SU" || a=1
    mt_runs_merge "bash payload/hooks/$name" "$SU" || b=1
    mt_api_merge_untold "bash payload/hooks/$name" || c=1
    printf '%s\t%s%s%s\t%s\n' "$name" "$a" "$b" "$c" "$MT_API_WHY" >> "$BESIDE/suite-answers"
  done < "$BESIDE/suite-want"
) > "$BESIDE/out" 2>&1
beside_rc=$?
if [ "$beside_rc" = 0 ]; then pass; else fail "the cases could not be asked side by side (exit $beside_rc: 9 is a reading before that did not load): $(head -3 "$BESIDE/out")"; fi
cases="$(grep -c . "$CASES" 2>/dev/null)"; typed="$(grep -c '^typed@@' "$CASES" 2>/dev/null)"
answers="$(grep -c . "$BESIDE/answers" 2>/dev/null)"
if [ "${cases:-0}" -ge 590 ] && [ "${answers:-0}" = "$(( ${cases:-0} + ${typed:-0} ))" ]; then pass; else fail "${answers:-0} answers were given for ${cases:-0} cases, ${typed:-0} of them typed and so asked twice, where at least 590 cases are expected and one answer for each asking"; fi
refused="$(grep -c "$(printf '\t')000\$" "$BESIDE/answers" 2>/dev/null)"; quiet="$(grep -c "$(printf '\t')111\$" "$BESIDE/answers" 2>/dev/null)"
in_script="$(grep -c "^script$(printf '\t')000\$" "$BESIDE/answers" 2>/dev/null)"
if [ "${refused:-0}" -ge 250 ] && [ "${quiet:-0}" -ge 270 ] && [ "${in_script:-0}" -ge 140 ]; then pass; else fail "the cases do not hold enough of each answer: ${refused:-0} refused as a merge nothing can name (${in_script:-0} of them in a script) and ${quiet:-0} read as no merge, where 250, 140 and 270 are the least expected, about half of the 518, 298 and 549 counted on 2026-12-26"; fi
while IFS=$'\t' read -r name want; do
  got="$(grep "^$name$(printf '\t')" "$BESIDE/suite-answers" 2>/dev/null)"; got_code="${got#*$'\t'}"; got_code="${got_code%%$'\t'*}"
  if [ "$got_code" = "$want" ]; then pass; else fail "a suite's plain run in a checkout that carries the runner, $name, asked with both readings: answered [$got_code], not $want (000 is refused as a merge nothing can name, 111 is no merge): ${got##*$'\t'}"; fi
done < "$BESIDE/suite-want"
if [ -s "$BESIDE/differ" ]; then fail "the two readings differ on $(wc -l < "$BESIDE/differ" | tr -d ' ') answers, the first: $(head -3 "$BESIDE/differ")"; else pass; fi
echo "  ${cases:-0} cases, ${answers:-0} answers: ${refused:-0} refused as a merge nothing can name (${in_script:-0} in a script), ${quiet:-0} read as no merge"
for fn_least in ps__handed_at:790 ps__handed_reads:90 ps__fn_file_defs:320 ps__push_lettered:610 ps_handed_push:190; do
  fn="${fn_least%%:*}"; least="${fn_least#*:}"
  asked="$(grep -c "^$fn\$" "$BESIDE/asked" 2>/dev/null)"
  echo "  $fn asked side by side ${asked:-0} times"
  if [ "${asked:-0}" -ge "$least" ]; then pass; else fail "$fn was asked side by side ${asked:-0} times over the cases, fewer than $least, about half of what was counted on 2026-12-26, so the cases no longer reach it as they did"; fi
done

echo "merge-handed-beside: a fault in the shared reader is recorded as a difference (#5764)"

printf '%s\n' "echo() { \"\$@\"; }" "echo $MERGE 71" > "$FEAT/beside-defs.sh"
reach() {
  mt_is_pr_merge "arch -arm64 $MERGE 71" "$FEAT"; mt_api_merge_untold "arch -arm64 $MERGE 71"
  mt_is_pr_merge "arch -arm64 git push origin HEAD:main --follow-tags" "$FEAT"; mt_api_merge_untold "arch -arm64 git push origin HEAD:main --follow-tags"
  mt_is_pr_merge "bash beside-defs.sh" "$FEAT"; mt_api_merge_untold "bash beside-defs.sh"
}
fault() {
  ( MERGE_HANDED_FAULT="$1"; MERGE_HANDED_DIFFER="$BESIDE/fault-$1"; MERGE_HANDED_ASKED=""
    . "$BEFORE" || exit 9
    reach ) > /dev/null 2>&1
  if grep -q "^$2"$'\t' "$BESIDE/fault-$1" 2>/dev/null; then pass; else fail "a shared reader whose $2 is broken left no difference recorded under its name"; fi
}
( MERGE_HANDED_FAULT=""; MERGE_HANDED_DIFFER="$BESIDE/fault-none"; MERGE_HANDED_ASKED="$BESIDE/fault-asked"
  . "$BEFORE" || exit 9
  reach ) > /dev/null 2>&1
if [ -s "$BESIDE/fault-asked" ] && [ ! -s "$BESIDE/fault-none" ]; then pass; else fail "control: the commands the faults are shown on were not asked side by side, or differ with no fault: $(head -3 "$BESIDE/fault-none" 2>/dev/null)"; fi
fault at ps__handed_at
fault reads ps__handed_reads
fault defs ps__fn_file_defs
fault lettered ps__push_lettered
fault whole ps_handed_push
rm -f "$FEAT/beside-defs.sh"

mpr_harness_result
