#!/usr/bin/env bash

export GIT_ALLOW_PROTOCOL=file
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
msr_tests_through "$HOOK_DIR/lib/push-scope.sh" "$HOOK_DIR/lib/merge-first-words.sh" "$HOOK_DIR/lib/script-run-words.sh"

echo "merge-script-route: a long text's newlines are made spaces by read (#3772)"

flat_rows=0
flat_texts="$(printf '%s\x1e' 'one line' $'two\nlines' $'\nstarts with one' $'ends with one\n' $'\n' $'\n\n\n' \
  $'an empty line\n\nbetween' $'  blanks kept  \n\ttabs kept\t\n  ' $'a back\\slash\\\nand $HOME and `tick`' 'x')"
while IFS= read -r -d $'\x1e' sample; do
  flat_rows=$((flat_rows + 1))
  if ! declare -F mt__flat >/dev/null; then fail "lib/merge-target.sh has no mt__flat, the one way it makes a text's newlines spaces"; continue; fi
  mt__flat "$sample"
  if [ "$MT__FLAT" = "${sample//$'\n'/ }" ]; then pass
  else fail "mt__flat made [$MT__FLAT] of text $flat_rows, where the pattern makes [${sample//$'\n'/ }]"; fi
  mt__flat "$sample" $'\x1d'
  if [ "$MT__FLAT" = "${sample//$'\n'/$'\x1d'}" ]; then pass
  else fail "mt__flat with a separator of its own made [$MT__FLAT] of text $flat_rows, where the pattern makes [${sample//$'\n'/$'\x1d'}]"; fi
done <<< "$flat_texts"
if [ "$flat_rows" -eq 10 ]; then pass; else fail "control: $flat_rows texts were asked of mt__flat, not the 10 written"; fi
if declare -F mt__flat >/dev/null && mt__flat "" && [ "$MT__FLAT" = "" ]; then pass; else fail "mt__flat did not make the empty text of the empty text"; fi
slow_lines=""; slow_homes=""
for slow_home in merge-target.sh:mt__flat push-scope.sh:ps__flat; do
  slow_lib="${slow_home%%:*}"
  if grep -q "^${slow_home#*:}() {" "$HOOK_DIR/lib/$slow_lib" 2>/dev/null; then slow_homes+="$slow_lib "; fi
  slow_in="$(grep -n -v -E '^[[:space:]]*#' "$HOOK_DIR/lib/$slow_lib" 2>/dev/null | grep -F "//\$'\\n'/" | cut -c 1-80)"
  [ -z "$slow_in" ] || slow_lines+="lib/$slow_lib: $slow_in"$'\n'
done
if [ "$slow_homes" = "merge-target.sh push-scope.sh " ]; then pass
else fail "control: the search for a pattern substitution of a newline read [$slow_homes], not both libraries the reader's code lives in, each found by the function it makes a text's newlines spaces with (mt__flat in lib/merge-target.sh, ps__flat in lib/push-scope.sh)"; fi
if [ -z "$slow_lines" ]; then pass
else fail "the reader's code makes a text's newlines spaces by pattern substitution, which costs the square of a long text in bash 3.2; use ps__flat, or mt__flat in lib/merge-target.sh: $slow_lines"; fi
slow_found="$(printf '%s\n' '  cmd="${cmd//$'"'"'\n'"'"'/ }"' | grep -n -v -E '^[[:space:]]*#' | grep -F "//\$'\\n'/" | cut -c 1-80)"
if [ -n "$slow_found" ]; then pass
else fail "control: the search for a pattern substitution of a newline does not find one written out"; fi

echo "merge-script-route: a long script is read once, not once for each command naming a push (#3772)"

msr_long_world
long_rows=1200
{
  printf 'seen="$(printf %%s "git push origin topic")"\n'
  long_n=0
  while [ "$long_n" -lt "$long_rows" ]; do
    printf 'echo "row %s"\nrefused "git push origin topic-%s" "%*s"\n: a line that runs nothing\n' \
      "$long_n" "$long_n" "$((long_n % 50))" ""
    long_n=$((long_n + 1))
  done
  printf 'git push origin topic\n'
} | script scripts/long-suite.sh
: > "$LONG/starts"
long_rc=0
( PATH="$LONG/bin:$PATH"; mt_is_pr_merge "bash scripts/long-suite.sh" "$REPO" ) || long_rc=$?
long_starts="$(grep -c start "$LONG/starts")"
if [ "$long_rc" -eq 1 ]; then pass
else fail "control: a long script that pushes a topic branch was not read as no merge (rc $long_rc)"; fi
if [ "$long_starts" -gt 0 ]; then pass
else fail "control: the stand in python3 counted no start of the word reader, so the count below measures nothing"; fi
long_bound=60
long_lines="$(grep -c '' "$REPO/scripts/long-suite.sh")"
long_pushes="$(grep -c 'git push' "$REPO/scripts/long-suite.sh")"
long_said="one reading of a script of $long_lines lines, $long_pushes of them naming a push, started the word reader $long_starts times, where the bound is $long_bound"
if [ "$long_starts" -le "$long_bound" ]; then pass
else fail "$long_said"; fi
if [ "$long_pushes" -gt "$((long_bound * 10))" ]; then pass
else fail "control: the long script names a push on $long_pushes lines, too few for a bound of $long_bound starts to tell one reading from a start for each"; fi
if [ "$long_lines" -eq "$((long_rows * 3 + 2))" ] && [ "$long_pushes" -eq "$((long_rows + 2))" ]; then pass
else fail "control: the long script holds $long_lines lines, $long_pushes of them naming a push, where $long_rows rows make $((long_rows * 3 + 2)) and $((long_rows + 2))"; fi
keep_text="$(keep_n=0; while [ "$keep_n" -lt 300 ]; do printf 'echo "row %s"\n' "$keep_n"; keep_n=$((keep_n + 1)); done)"
(
  PATH="$LONG/bin:$PATH"
  ps__forget; : > "$LONG/starts"
  ps__read "$keep_text" || :
  printf '%s' "${#PS__M_KEY[@]}" > "$LONG/keep.brought"
  ps__read 'echo "another command"' || :
  ps__read "$keep_text" || :
  grep -c start "$LONG/starts" > "$LONG/keep.starts"
)
if [ "$(cat "$LONG/keep.brought")" -gt "$PS__M_MAX" ]; then pass
else fail "control: a text of 300 commands brought $(cat "$LONG/keep.brought") readings, no more than the store's bound of $PS__M_MAX, so the row below holds nothing"; fi
if [ "$(cat "$LONG/keep.starts")" = 2 ]; then pass
else fail "a text whose reading brings more readings than the store's bound, then another command, then the same text again started the word reader $(cat "$LONG/keep.starts") times, not 2: the first reading was not held"; fi

echo "merge-script-route: a script's commands that hold a substitution and name a push are read in one start (#3772)"

each_rows=400
{
  each_n=0
  while [ "$each_n" -lt "$each_rows" ]; do
    printf 'out="$(answer "$gate" "git push origin topic-%s")"\n' "$each_n"
    each_n=$((each_n + 1))
  done
  printf 'git push origin topic\n'
} | script scripts/each-suite.sh
each_bound=20
each_lines="$(grep -c '' "$REPO/scripts/each-suite.sh")"
each_held="$(grep -c '\$(.*git push' "$REPO/scripts/each-suite.sh")"
: > "$LONG/starts"
each_rc=0
( PATH="$LONG/bin:$PATH"; mt_is_pr_merge "bash scripts/each-suite.sh" "$REPO" ) || each_rc=$?
each_starts="$(grep -c start "$LONG/starts")"
if [ "$each_rc" -eq 1 ]; then pass
else fail "control: a script that pushes a topic branch after lines that only write a push out was not read as no merge (rc $each_rc)"; fi
if [ "$each_starts" -gt 0 ]; then pass
else fail "control: the stand in python3 counted no start of the word reader, so the count below measures nothing"; fi
if [ "$each_held" -gt "$((each_bound * 10))" ]; then pass
else fail "control: the script names a push inside a substitution on $each_held lines, too few for a bound of $each_bound starts to tell one start from a start for each"; fi
if [ "$each_starts" -le "$each_bound" ]; then pass
else fail "one reading of a script of $each_lines lines, $each_held of them naming a push inside a substitution, started the word reader $each_starts times, where the bound is $each_bound"; fi
{
  each_n=0
  while [ "$each_n" -lt "$each_rows" ]; do
    printf 'out=`answer "$gate" "git push origin topic-%s"`\n' "$each_n"
    each_n=$((each_n + 1))
  done
  printf 'git push origin topic\n'
} | script scripts/tick-suite.sh
tick_held="$(grep -c '`.*git push' "$REPO/scripts/tick-suite.sh")"
: > "$LONG/starts"
tick_rc=0
( PATH="$LONG/bin:$PATH"; mt_is_pr_merge "bash scripts/tick-suite.sh" "$REPO" ) || tick_rc=$?
tick_starts="$(grep -c start "$LONG/starts")"
if [ "$tick_rc" -eq 1 ] && [ "$tick_starts" -gt 0 ] && [ "$tick_held" -gt "$((each_bound * 10))" ]; then pass
else fail "control: a script of $tick_held lines that write a push out inside backticks, then push a topic branch, was not read as no merge with the starts counted (rc $tick_rc, $tick_starts starts)"; fi
if [ "$tick_starts" -le "$each_bound" ]; then pass
else fail "one reading of a script with $tick_held lines naming a push inside backticks started the word reader $tick_starts times, where the bound is $each_bound"; fi

echo "merge-script-route: a script's pushes ask git about their folder once, not once for each push (#3772)"

msr_cost_world
cost_asks() {
  : > "$COST/git-starts"
  ( PATH="$COST/bin:$PATH"; export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1; mt_is_pr_merge "bash $1" "$COST/repo" )
}
pushes_rows=300
{
  pushes_n=0
  while [ "$pushes_n" -lt "$pushes_rows" ]; do
    printf 'git push origin topic-%05d\n' "$pushes_n"
    pushes_n=$((pushes_n + 1))
  done
} > "$COST/repo/scripts/pushes.sh"
pushes_rc=0
cost_asks scripts/pushes.sh || pushes_rc=$?
pushes_starts="$(grep -c '^start' "$COST/git-starts")"
pushes_bound=20
if [ "$(git -C "$COST/repo" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null)" = origin/main ]; then pass
else fail "control: the repository the pushes stand in has no default branch a push could be judged against, so the rows below ask about nothing"; fi
if [ "$pushes_rc" -eq 1 ]; then pass
else fail "control: a script that pushes $pushes_rows topic branches was not read as no merge (rc $pushes_rc)"; fi
if grep -q '^start .*symbolic-ref' "$COST/git-starts"; then pass
else fail "control: reading the script never asked git for the default branch, so its pushes were not judged and the count below measures nothing"; fi
if [ "$pushes_rows" -gt "$((pushes_bound * 10))" ]; then pass
else fail "control: the script pushes on $pushes_rows lines, too few for a bound of $pushes_bound starts to tell one question from a start for each"; fi
if [ "$pushes_starts" -le "$pushes_bound" ]; then pass
else fail "one reading of a script of $pushes_rows pushes from one folder started git $pushes_starts times, where the bound is $pushes_bound"; fi

echo "merge-script-route: a script's pushes that hold a substitution are emptied and read several to a start (#3772)"

subst_rows=300
subst_bound=40
{
  subst_n=0
  while [ "$subst_n" -lt "$subst_rows" ]; do
    printf 'git push origin "$(echo side)" topic-%05d\n' "$subst_n"
    subst_n=$((subst_n + 1))
  done
} > "$COST/repo/scripts/subst-own.sh"
{
  subst_n=0
  while [ "$subst_n" -lt "$subst_rows" ]; do
    printf 'git push origin "$(echo topic-%05d)"\n' "$subst_n"
    subst_n=$((subst_n + 1))
  done
} > "$COST/repo/scripts/subst-one.sh"
if [ "$(sed 's/\$([^)]*)/$()/' "$COST/repo/scripts/subst-own.sh" | sort -u | grep -c 'git push')" -eq "$subst_rows" ] \
  && [ "$(sed 's/\$([^)]*)/$()/' "$COST/repo/scripts/subst-one.sh" | sort -u | grep -c 'git push')" -eq 1 ]; then pass
else fail "control: with their substitutions emptied the lines of the two scripts are not $subst_rows texts and one text, so the rows below do not hold the two shapes they are about"; fi
if [ "$subst_rows" -gt "$((subst_bound * 5))" ]; then pass
else fail "control: the scripts push on $subst_rows lines, too few for a bound of $subst_bound starts to tell a few starts from one for each"; fi
for subst_kind in own one; do
  : > "$LONG/starts"
  subst_rc=0
  ( PATH="$LONG/bin:$PATH"; export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1; mt_is_pr_merge "bash scripts/subst-$subst_kind.sh" "$COST/repo" ) || subst_rc=$?
  subst_starts="$(grep -c start "$LONG/starts")"
  if [ "$subst_rc" -eq 1 ] && [ "$subst_starts" -gt 0 ]; then pass
  else fail "control: a script of $subst_rows pushes of topic branches, each holding a substitution (scripts/subst-$subst_kind.sh), was not read as no merge with the starts of the word reader counted (rc $subst_rc, $subst_starts starts)"; fi
  if [ "$subst_starts" -le "$subst_bound" ]; then pass
  else fail "one reading of a script of $subst_rows pushes that each hold a substitution (scripts/subst-$subst_kind.sh) started the word reader $subst_starts times, where the bound is $subst_bound"; fi
done

bare_texts=('git push origin "$(git branch --show-current)"' 'out=$(cd A && git push)' 'x=`git push` && echo "$(date)"'
  "echo 'a quote that never closes \$(git push" 'git push "$(echo a substitution that never closes' '' $'echo "$(date)"\n\n'
  "$(printf 'echo "caf\303\251 $(date)" && git push')" 'git push origin topic' $'git push origin "$(\ngit branch\n)" topic')
bare_want=""; bare_head=""; bare_emptied=0
for bare_t in "${bare_texts[@]}"; do
  bare_one="$(printf '%s' "$bare_t" | python3 "$HOOK_DIR/lib/shell-words.py" bare)"
  [ "$bare_one" = "$bare_t" ] || bare_emptied=$((bare_emptied + 1))
  bare_head+="${bare_head:+ }b"; bare_want+="$bare_one"$'\x1e'
done
bare_got="$(printf '%s\x1e' "${bare_texts[@]}" | python3 "$HOOK_DIR/lib/shell-words.py" bare-each "${#bare_texts[@]}"; printf '%s' "$?")"
if [ "$bare_emptied" -ge 5 ] && [ "$bare_emptied" -lt "${#bare_texts[@]}" ]; then pass
else fail "control: of ${#bare_texts[@]} commands the bare mode emptied $bare_emptied, so the row below does not hold both a command it changes and one it leaves"; fi
if [ "$bare_got" = "$bare_head"$'\x1e'"${bare_want}0" ]; then pass
else fail "lib/shell-words.py bare-each did not print, for ${#bare_texts[@]} commands, a word for each and then what its bare mode prints for each: [$(printf '%s' "$bare_got" | tr '\034\035\036\037' '~^|,' | cut -c 1-300)]"; fi
bare_got="$(printf '%s\x1e' 'git push "$(date)"' $'echo a\x1eb "$(date)"' | python3 "$HOOK_DIR/lib/shell-words.py" bare-each 2; printf '%s' "$?")"
if [ "$bare_got" = 65 ]; then pass
else fail "lib/shell-words.py bare-each did not exit 65 printing nothing for two commands that arrive as three: [$(printf '%s' "$bare_got" | tr '\034\035\036\037' '~^|,' | cut -c 1-120)]"; fi

acts_lines=('git push origin "$(echo a)" one' 'out=$(git push origin two)' 'git push origin `echo c` three'
  'v=`git push origin four`' 'echo "$(date)" five' 'git push origin "$(echo f)" six' 'w="$(git push origin seven)"'
  'git push origin "$(echo h)" eight' 'git push origin "$(echo a)" one' 'git push origin "$(echo j)" ten'
  'x=$(git push origin eleven)' 'git push origin "$(echo l)" twelve' 'y=`echo "$(date)"`' 'git push origin "$(echo n)" fourteen')
acts_want=""
for acts_line in "${acts_lines[@]}"; do
  acts_want+="$(ps__forget; ps__action_records "$acts_line" ps_is_git_push)"
done
acts_kept="${acts_want//[!$'\x1e']/}"
if [ "${#acts_kept}" -eq 12 ] && ! holds "$acts_want" 'out=' && ! holds "$acts_want" 'v=' && ! holds "$acts_want" 'echo "$(date)"' && holds "$acts_want" 'origin eleven'; then pass
else fail "control: asked about one at a time, the ${#acts_lines[@]} lines gave ${#acts_kept} pushes, not 12 with every command that only holds one dropped: [$(printf '%s' "$acts_want" | tr '\034\035\036\037' '~^|,')]"; fi
mkdir -p "$LONG/acts-bin"
printf '#!/bin/sh\necho start >> "%s"\ncase " $* " in *" bare-each "*)\n  echo several >> "%s"\n  case "$(cat "%s")" in\n    fail) exit 1 ;;\n    short) cat > /dev/null; printf "b\\036git push\\036"; exit 0 ;;\n  esac ;;\nesac\nexec "%s" "$@"\n' \
  "$LONG/starts" "$LONG/acts-several" "$LONG/acts-how" "$long_py" > "$LONG/acts-bin/python3"
chmod +x "$LONG/acts-bin/python3"
for acts_how in whole fail short; do
  : > "$LONG/starts"; : > "$LONG/acts-several"
  printf '%s' "$acts_how" > "$LONG/acts-how"
  acts_got="$(PATH="$LONG/acts-bin:$PATH"; ps__forget; ps__action_records "$(printf '%s\n' "${acts_lines[@]}")" ps_is_git_push; printf 'rc=%s' "$?")"
  if [ "$acts_got" = "${acts_want}rc=0" ]; then pass
  else fail "a text of ${#acts_lines[@]} lines, asked about whole with the reader's start of several set to $acts_how, gave other pushes than its lines give asked about one at a time: [$(printf '%s' "$acts_got" | tr '\034\035\036\037' '~^|,')] where the lines alone give [$(printf '%s' "$acts_want" | tr '\034\035\036\037' '~^|,')]"; fi
  printf '%s %s\n' "$(grep -c start "$LONG/starts")" "$(grep -c several "$LONG/acts-several")" > "$LONG/acts-$acts_how.n"
done
read -r acts_whole_starts acts_whole_several < "$LONG/acts-whole.n"
read -r acts_fail_starts acts_fail_several < "$LONG/acts-fail.n"
read -r acts_short_starts acts_short_several < "$LONG/acts-short.n"
if [ "$acts_whole_several" -ge 2 ] && [ "$acts_fail_several" -eq 1 ] && [ "$acts_short_several" -eq 1 ] \
  && [ "$acts_fail_starts" -gt "$acts_whole_starts" ] && [ "$acts_short_starts" -gt "$acts_whole_starts" ]; then pass
else fail "control: the text was not emptied several to a start more than once with the reader as it is ($acts_whole_several such starts of $acts_whole_starts), and once and no more where that start failed ($acts_fail_several of $acts_fail_starts) or answered short ($acts_short_several of $acts_short_starts)"; fi

echo "merge-script-route: a script twice as long costs about twice the work, whatever the length of its lines (#3772)"

steps_of() {
  local n=0
  {
    while [ "$n" -lt "$1" ]; do
      printf 'out="$(answer "$gate" "git push origin topic-%05d")"\n' "$n"
      n=$((n + 1))
    done
    printf 'git push origin topic\n'
  } | script "scripts/steps-$1.sh"
  : > "$LONG/steps-$1"
  ( set -T; trap 'printf x >&9' DEBUG; mt_is_pr_merge "bash scripts/steps-$1.sh" "$REPO" ) 9>> "$LONG/steps-$1" || :
  wc -c < "$LONG/steps-$1" | tr -d ' '
}
steps_few_lines=150
steps_many_lines=$((steps_few_lines * 2))
steps_few="$(steps_of "$steps_few_lines")"
steps_many="$(steps_of "$steps_many_lines")"
steps_lengths="$(awk 'NR <= '"$steps_many_lines"' { print length($0) }' "$REPO/scripts/steps-$steps_many_lines.sh" | sort -u | grep -c '')"
if [ "$steps_lengths" -eq 1 ]; then pass
else fail "control: the lines of the script are of $steps_lengths lengths, not one, so the row below does not hold the shape it is about"; fi
if [ "$steps_few" -gt "$((steps_few_lines * 20))" ]; then pass
else fail "control: reading a script of $steps_few_lines lines counted $steps_few commands, too few to be the reading, so the trap counted nothing"; fi
if [ "$((steps_many * 2))" -le "$((steps_few * 5))" ]; then pass
else fail "a script of $steps_many_lines lines of one length cost $steps_many commands to read where one of $steps_few_lines lines cost $steps_few: more than two and a half times the work for twice the lines"; fi

echo "merge-script-route: a command that sets twice as many names costs about twice the work to keep their values (#3772)"

names_steps() {
  : > "$LONG/names-$1"
  (
    . "$HOOK_DIR/lib/merge-target.sh"
    names_n=0
    set -T; trap 'printf x >&9' DEBUG
    while [ "$names_n" -lt "$1" ]; do mt__hvar_set "name_$names_n=value $names_n"; names_n=$((names_n + 1)); done
    trap - DEBUG
    mt__hvar_set "name_0=value 0"; mt__hvar_set "name_0=another"
    names_same=0
    while [ "$names_same" -lt 40 ]; do mt__hvar_set "name_1=value $names_same of many"; names_same=$((names_same + 1)); done
    printf '%s' "${#MT__HV_NAMES[@]}" > "$LONG/names-$1.kept"
  ) 9>> "$LONG/names-$1"
  wc -c < "$LONG/names-$1" | tr -d ' '
}
names_few_count=150
names_many_count=$((names_few_count * 2))
names_few="$(names_steps "$names_few_count")"
names_many="$(names_steps "$names_many_count")"
if [ "$names_few" -gt "$((names_few_count * 5))" ]; then pass
else fail "control: keeping a value for each of $names_few_count names counted $names_few commands, too few to be the keeping, so the trap counted nothing"; fi
if [ "$((names_many * 2))" -le "$((names_few * 5))" ]; then pass
else fail "keeping a value for each of $names_many_count names cost $names_many commands where $names_few_count names cost $names_few: more than two and a half times the work for twice the names"; fi
names_want=$((names_many_count + 1 + MT_HTTP_FILLINGS))
if [ "$(cat "$LONG/names-$names_many_count.kept")" = "$names_want" ]; then pass
else fail "after $names_many_count names were given one value each, one of them the same value again and another, and one of them 40 values more, $(cat "$LONG/names-$names_many_count.kept") values are kept, not $names_want"; fi

script_route_result
