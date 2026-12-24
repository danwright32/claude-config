#!/usr/bin/env bash

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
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
mpr_world
mpr_gates
mpr_tests_through "$HOOK_DIR/lib/shell-words.py" "$HOOK_DIR/lib/merge-target.sh" "$HOOK_DIR/lib/push-scope.sh" "$HOOK_DIR/lib/merge-first-words.sh" "$HOOK_DIR/lib/script-run-words.sh" "$HOOK_DIR/zsh_builtin_gate.py"
mpr_zsh_words
mpr_zsh_forms
# shellcheck source=lib/script-run-words.sh
. "$HOOK_DIR/lib/script-run-words.sh"
payload() { printf '{"tool_name":"Bash","tool_input":{"command":%s}}' "$(json "$1")"; }

echo "merge-push-route: a merge or a push behind a count, a brace or a cd only zsh reads, and the reader itself (#3772)"

while IFS= read -r form; do
  [ -n "$form" ] || continue
  for x in 'gh pr merge 7 --squash' './ship.sh' 'git push origin HEAD:main'; do
    cmd="${form//@X@/$x}"
    if mt_is_pr_merge "$cmd" "$FEAT" && mt_runs_merge "$cmd" "$FEAT"; then pass; else fail "behind a duration that holds a blank, not read as a merge by both questions: [$cmd]"; fi
  done
  cmd="${form//@X@/./x.sh}"
  if srw_may_run_script "$(payload "$cmd")"; then pass; else fail "the first filter did not pass on a script behind a duration that holds a blank: [$cmd]"; fi
done <<'SPACED_DURATIONS'
timeout $(( 60 )) @X@
timeout $[ 60 ] @X@
timeout ${T:- 60 } @X@
timeout -k 5 $(( 60 )) @X@
gtimeout $( echo 60 ) @X@
SPACED_DURATIONS
while IFS= read -r form; do
  [ -n "$form" ] || continue
  for x in 'gh pr merge 7 --squash' './ship.sh' 'git push origin HEAD:main'; do
    cmd="${form//@X@/$x}"
    if mt_is_pr_merge "$cmd" "$FEAT" && mt_runs_merge "$cmd" "$FEAT"; then pass; else fail "behind a count whose end cannot be told, not read as a merge by both questions: [$cmd]"; fi
  done
done <<'UNTOLD_COUNTS'
repeat $[ 1 @X@
repeat $[ $(( 1 )) ] @X@
timeout $[ 60 @X@
UNTOLD_COUNTS
while IFS= read -r form; do
  [ -n "$form" ] || continue
  for x in 'gh pr merge 7 --squash -t "a b"' 'gh pr merge 7 --squash --subject "a b"' "$CURL_MERGE -H \"X-Note: a b\"" './ship.sh "a b"' 'git push origin HEAD:main -o "a b"' \
    'gh pr merge 7 --squash' './ship.sh' 'git push origin HEAD:main'; do
    cmd="${form//@X@/$x}"
    if mt_is_pr_merge "$cmd" "$FEAT" && mt_runs_merge "$cmd" "$FEAT"; then pass; else fail "behind a count whose end cannot be told and holds a quote, not read as a merge by both questions: [$cmd]"; fi
  done
done <<'UNTOLD_QUOTED'
repeat $[ "1 " ] @X@
repeat $[ 1 + "2 -2" ] @X@
repeat $[ 1 + "2" ] @X@
timeout $[ 60 + "2 -2" ] @X@
gtimeout $[ "60 " ] @X@
timeout -k 5 $[ "60 " ] @X@
UNTOLD_QUOTED
out="$(python3 "$WORK/zsh-words.py" "$HOOK_DIR/lib/shell-words.py" past untold 2>&1)"
if [ "$out" = "['\"1 \" ] echo \"a b\"', '\" ] echo \"a b\"', '] echo \"a b\"', 'echo \"a b\"', '\"a b\"', 'b\"'] True [['/own'], ['/own'], ['/own'], ['/x']]" ]; then pass
else fail "the reader did not read each word behind a count whose end cannot be told as a text of its own, or gave a string or another reason for the runner, or followed a cd behind such a count: $out"; fi
nomerge "$FEAT" 'repeat 3 echo hi' "an echo behind repeat and a plain count"
nomerge "$FEAT" 'repeat $(( 2 )) print x' "a print behind repeat and an arithmetic count"
nomerge "$FEAT" 'repeat "2" echo hi' "an echo behind repeat and a count in quotes"
nomerge "$FEAT" 'timeout $(( 60 )) ls' "a listing behind timeout and an arithmetic duration"
nomerge "$FEAT" 'repeat $[ 1 ] git push origin feature' "a branch pushed to its own name behind repeat and a count in brackets"
nomerge "$FEAT" 'repeat $[ 1 echo hi' "an echo behind a count whose end cannot be told"
nomerge "$FEAT" 'repeat $[ "1 " ] echo "a b"' "an echo of a quoted word behind a count whose end cannot be told"
nomerge "$FEAT" 'repeat $[ 1 ] echo hi' "an echo behind repeat and a count in brackets"
nomerge "$FEAT" 'timeout $[ 60 + "2 -2" ] git commit -m "a b"' "a commit with a quoted message behind a duration whose end cannot be told"
nomerge "$FEAT" 'repeat $[ 1 + "2 -2" ] git push origin feature -o "a b"' "a branch pushed to its own name, with a quoted option, behind a count whose end cannot be told"
if srw_may_run_script "$(payload 'repeat $(( 2 )) print x')"; then fail "control: the first filter passed on a command that names no file to run: repeat \$(( 2 )) print x"; else pass; fi
while IFS= read -r form; do
  [ -n "$form" ] || continue
  for x in 'gh pr merge 7 --squash' 'git push origin HEAD:main'; do
    cmd="${form//@X@/$x}"
    if mt_is_pr_merge "$cmd" "$FEAT" && mt_runs_merge "$cmd" "$FEAT"; then pass; else fail "glued to the brace that opens a group, not read as a merge by both questions: [$cmd]"; fi
  done
done <<'ZSH_GLUED'
{@X@ }
{ true } always {@X@ }
{true; } always {@X@ }
if [[ -z x ]] { true } else {@X@ }
ZSH_GLUED
if srw_may_run_script "$(payload 'noglob ls -la')"; then fail "control: the first filter passed on a command that names no file to run: noglob ls -la"; else pass; fi
nomerge "$FEAT" 'noglob ls' "a listing behind noglob"
nomerge "$FEAT" 'repeat 3 echo x' "an echo behind repeat"
nomerge "$FEAT" 'nocorrect git status' "a status behind nocorrect"
nomerge "$FEAT" 'noglob git push origin feature' "a branch pushed to its own name behind noglob"
nomerge "$FEAT" 'noglob gh pr view 7' "a pull request read behind noglob"
nomerge "$FEAT" 'for x (1 2) echo $x' "an echo in a short loop"
nomerge "$FEAT" 'if [[ -n x ]] { true } else { git status }' "a status in a short if"
nomerge "$FEAT" 'repeat 2 ( echo hi )' "an echo in a group behind repeat"
nomerge "$FEAT" 'for x (1) ( ls )' "a listing in a group behind a short loop's head"
nomerge "$FEAT" 'repeat 2 ( git push origin feature )' "a branch pushed to its own name in a group behind repeat"
nomerge "$FEAT" 'noglob ( gh pr merge 7 )' "a group in parentheses behind a modifier, which zsh runs nothing of"
while IFS= read -r c; do
  [ -n "$c" ] || continue
  nomerge "$FEAT" "$c" "a word zsh reads in front of a command, standing as an argument"
done <<'ZSH_ARGUMENTS'
echo { gh pr merge 7 }
echo { gh pr merge 7; }
echo } gh pr merge 7
echo a } gh pr merge 7
echo noglob gh pr merge 7
echo nocorrect gh pr merge 7
echo - gh pr merge 7
echo builtin command gh pr merge 7
echo repeat 1 gh pr merge 7
echo repeat 1 { gh pr merge 7 }
echo for x in 1 gh pr merge 7
echo for x (1) gh pr merge 7
echo if [[ -n x ]] gh pr merge 7
echo if [[ -n x ]] { gh pr merge 7 }
echo function { gh pr merge 7 }
echo { true } always { gh pr merge 7 }
echo x } always { gh pr merge 7 }
echo always { gh pr merge 7 }
echo case x { x gh pr merge 7 }
printf '%s\n' { gh pr merge 7 }
printf '%s\n' noglob gh pr merge 7
printf '%s\n' repeat 1 gh pr merge 7
printf '%s\n' function { gh pr merge 7; }
printf '%s\n' if [[ -n x ]] gh pr merge 7
git commit -m "repeat 1 gh pr merge 7"
git commit -m "noglob gh pr merge 7"
git commit -m "{ gh pr merge 7 }"
git commit -m "for x (1) gh pr merge 7"
git commit -m 'function { gh pr merge 7 }'
git commit -m fix { gh pr merge 7 }
grep -n noglob gh pr merge 7
grep -e repeat 1 gh pr merge 7
grep { gh pr merge 7 } notes.txt
grep -c '{ gh pr merge 7 }' notes.txt
grep '}' gh pr merge 7
ls { gh pr merge 7 }
true { gh pr merge 7 }
echo { git push origin HEAD:main }
echo noglob git push origin HEAD:main
echo repeat 1 git push origin HEAD:main
echo { ./ship.sh }
echo noglob ./ship.sh
noglob echo { gh pr merge 7 }
if true; then echo { gh pr merge 7 }; fi
echo x | grep { gh pr merge 7 }
print -r -- { gh pr merge 7
ZSH_ARGUMENTS
while IFS= read -r c; do
  [ -n "$c" ] || continue
  if mt_is_pr_merge "$c" "$FEAT" && mt_runs_merge "$c" "$FEAT"; then pass; else fail "a merge in a group that opens where a command can start was not read by both questions: [$c]"; fi
done <<'ZSH_GROUPS'
echo x; { gh pr merge 7 }
echo { x }; gh pr merge 7
echo { x } && { gh pr merge 7 }
time { gh pr merge 7 }
if [[ -n x ]] { true } elif [[ -n y ]] { gh pr merge 7 }
ZSH_GROUPS
while IFS= read -r c; do
  [ -n "$c" ] || continue
  if mt_is_pr_merge "$c" "$FEAT" && mt_runs_merge "$c" "$FEAT"; then pass; else fail "a merge or a push with a brace among its own words was not read by both questions: [$c]"; fi
done <<'ZSH_BRACE_WORDS'
echo 7 | xargs -I {} gh pr merge {}
find . -name x -exec gh pr merge 7 {} +
{ git push origin {main,dev} }
ZSH_BRACE_WORDS
for c in "noglob cd $FEAT; ./ship.sh" "builtin cd $FEAT && ./ship.sh" "repeat 1 cd $FEAT; ./ship.sh" "repeat \$(( 1 )) cd $FEAT; ./ship.sh"; do
  if mt_is_pr_merge "$c" "$OWN" && mt_runs_merge "$c" "$OWN"; then pass; else fail "a merging script run after a cd behind a word of zsh's was not read as a merge by both questions: [$c]"; fi
done
c="repeat \$[ 1 + \"0\" ] echo cd $OWN; ./ship.sh"
if mt_is_pr_merge "$c" "$FEAT" && mt_runs_merge "$c" "$FEAT"; then pass; else fail "a merging script run after an echo of a cd's words behind a count whose end cannot be told was not read as a merge by both questions: [$c]"; fi
nomerge "$OWN" "repeat \$[ 1 + \"0\" ] cd $FEAT; git status" "a status after a cd behind a count whose end cannot be told"
mpr_write_quiet_script
nomerge "$OWN" "repeat \$[ 1 + \"0\" ] ./quiet.sh \"a b\"" "a script that merges nothing, handed a quoted word behind a count whose end cannot be told"
for c in "repeat 1 ( cd $FEAT; ./ship.sh )" "for x (1) ( cd $FEAT && ./ship.sh )" "repeat 1 ( cd $FEAT; ./ship.sh ); ./quiet.sh"; do
  if mt_is_pr_merge "$c" "$OWN" && mt_runs_merge "$c" "$OWN"; then pass; else fail "a merging script run after a cd in a group behind a word of zsh's was not read as a merge by both questions: [$c]"; fi
done
nomerge "$FEAT" "repeat 1 ( cd $OWN; ./quiet.sh )" "a script that merges nothing, run after a cd in a group behind repeat"
nomerge "$OWN" "repeat 1 ( cd $FEAT; git status ); ./quiet.sh" "a script that merges nothing, run after a group behind repeat that holds a cd"
out="$(python3 "$WORK/zsh-words.py" "$HOOK_DIR/lib/shell-words.py" past 2>&1)"
if [ "$out" = "['gh pr merge 7', 'git push', 'gh pr view 7', './ship.sh'] ['/x', '/x', '/x', '/x', None, None] ['{ true ', '} always ', '{ git status ', '}'] ['-', 'builtin', 'nocorrect', 'noglob', 'repeat']" ]; then pass
else fail "the reader, told to pass coproc over, did not read through zsh's words in front of a command: $out"; fi
out="$(python3 "$WORK/zsh-words.py" "$HOOK_DIR/lib/shell-words.py" name 2>&1)"
if [ "$out" = "['gh pr merge 7', 'git push', 'gh pr view 7', './ship.sh'] ['/x', '/x', '/x', '/x', None, None] ['{ true ', '} always ', '{ git status ', '}'] ['-', 'builtin', 'nocorrect', 'noglob', 'repeat']" ]; then pass
else fail "#4597 the reader, asked for nothing, did not read through zsh's words in front of a command: $out"; fi
out="$(python3 "$WORK/zsh-words.py" "$HOOK_DIR/lib/shell-words.py" names 2>&1)"
if [ "$out" = "['noglob gh pr merge 7', 'repeat 2 git push', 'for x (1) gh pr view 7', '- ./ship.sh'] [None, None, None, None, None, None] ['{ true } always { git status }'] []" ]; then pass
else fail "the reader, asked for the modifiers as names, read through zsh's words in front of a command: $out"; fi
out="$(python3 "$WORK/zsh-words.py" "$HOOK_DIR/lib/shell-words.py" past in-shell 2>&1)"
if [ "$out" = "-:moves builtin:moves command:stays exec:stays nocorrect:moves noglob:moves []" ]; then pass
else fail "the reader does not read a cd as moving the shell behind exactly the modifiers zsh leaves one moving it behind, or reads one behind a word that is no modifier of its list (the last field): $out"; fi
if grep -q 'sw\.ZSH_MODIFIERS' "$HOOK_DIR/zsh_builtin_gate.py" && ! grep -Eq '"(noglob|nocorrect)"' "$HOOK_DIR/zsh_builtin_gate.py"; then pass
else fail "zsh_builtin_gate.py does not take zsh's precommand modifiers from the reader's list, or holds a list of its own"; fi
while IFS= read -r w; do
  [ -n "$w" ] || continue
  payload "$w log show --last 1m" | SHELL=/bin/zsh python3 "$HOOK_DIR/zsh_builtin_gate.py" >/dev/null 2>&1; rc=$?
  case "$w" in command) want=0 ;; *) want=3 ;; esac
  if [ "$rc" -eq "$want" ]; then pass; else fail "zsh_builtin_gate.py answered $rc, not $want, for zsh's log builtin behind [$w]"; fi
done <<< "$ZSH_MODIFIERS"
while IFS= read -r w; do
  [ -n "$w" ] || continue
  out="$(nopy_answer "$FEAT" "$w ./pushmain.sh")"
  case "$out" in "untold "*"script file"*) pass ;; *) fail "with no python3, a script that pushes to main behind [$w] was not refused: $out" ;; esac
done <<< "$ZSH_MODIFIERS"$'\n''repeat 1'$'\n''repeat $(( 1 ))'
out="$(nopy_answer "$FEAT" 'noglob ./pushown.sh')"
if [ "$out" = passed ]; then pass; else fail "with no python3, a script that pushes the branch to its own name behind noglob was refused: $out"; fi
for c in 'repeat $(( 1 )) ./pushmain.sh' 'repeat $[ 1 ] ./pushmain.sh' 'timeout $(( 60 )) ./pushmain.sh' 'timeout $[ 60 ] ./pushmain.sh'; do
  srw_may_run_script "$(payload "$c")"; rc=$?
  if [ "$rc" -eq 0 ] && [ "$SRW_NAMED" = direct ]; then pass; else fail "the first filter alone did not answer that a script is run behind a count or a duration that holds a blank: [$c]: exit $rc, named [$SRW_NAMED]"; fi
done
srw_may_run_script "$(payload 'repeat 3 echo hi')"; rc=$?
if [ "$rc" -eq 1 ] && [ -z "$SRW_NAMED" ]; then pass; else fail "control: the first filter alone answered that a script is run by [repeat 3 echo hi]: exit $rc, named [$SRW_NAMED]"; fi
while IFS= read -r c; do
  [ -n "$c" ] || continue
  got="no match"
  if payload_match "$c" "$RUNS_FILE_COUNT"; then got="${BASH_REMATCH[0]}"; fi
  if [ "$got" = "${c%z}" ]; then pass; else fail "the count pattern alone did not reach the last blank behind a count that one character of its set opens: [$c]: read [$got]"; fi
done <<'COUNT_OPENERS'
repeat $x y z
repeat a[ 1 ] z
repeat 1\ 1 z
repeat `echo 1` z
repeat ( 1 ) z
repeat {1,2} z
repeat '1 1' z
repeat \"1 1\" z
timeout $x y z
gtimeout a[ 1 ] z
COUNT_OPENERS
for c in 'repeat 3 echo hi' 'timeout 30 ls -la' 'repeat 3; echo $x y'; do
  got="no match"
  if payload_match "$c" "$RUNS_FILE_COUNT"; then got="${BASH_REMATCH[0]}"; fi
  if [ "$got" = "no match" ]; then pass; else fail "control: the count pattern alone matched where no count holds a character of its set: [$c]: read [$got]"; fi
done
count_ends() {
  local -a toks=()
  local k=0
  read -r -a toks <<< "$1"
  mt__past_count
  printf '%s:%s' "$k" "${toks[$k]:-}"
}
while IFS= read -r row; do
  [ -n "$row" ] || continue
  want="${row%%|*}"; c="${row#*|}"
  got="$(count_ends "$c")"
  if [ "$got" = "$want" ]; then pass; else fail "the count's end alone was not read where the count's word closes: [$c]: read [$got], not [$want]"; fi
done <<'COUNT_ENDS'
2:./pushmain.sh|repeat 1 ./pushmain.sh
4:./pushmain.sh|repeat $(( 1 )) ./pushmain.sh
4:./pushmain.sh|repeat $[ 1 ] ./pushmain.sh
8:./pushmain.sh|repeat $[ a[ 0 ] + 1 ] ./pushmain.sh
5:./pushmain.sh|repeat $( echo 1 ) ./pushmain.sh
3:./pushmain.sh|repeat `echo 1` ./pushmain.sh
6:./pushmain.sh|repeat "$( echo "1 " )" ./pushmain.sh
4:./pushmain.sh|repeat ${N:- 1 } ./pushmain.sh
4:./pushmain.sh|repeat ${:- 1 } ./pushmain.sh
3:./pushmain.sh|repeat "1 " ./pushmain.sh
4:./pushmain.sh|repeat '1 + 1' ./pushmain.sh
2:1|repeat $[ 1 ./pushmain.sh
4:|repeat $(( 1 ))
COUNT_ENDS

mpr_harness_result
