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
mpr_tests_through "$HOOK_DIR/lib/shell-words.py" "$HOOK_DIR/lib/merge-target.sh" "$HOOK_DIR/lib/push-scope.sh" "$HOOK_DIR/lib/merge-first-words.sh" "$HOOK_DIR/lib/script-run-words.sh"

echo "merge-push-route: a merge or a push behind a word only zsh reads in front of a command (#3772)"

mpr_zsh_words
case $'\n'"$ZSH_MODIFIERS"$'\n' in
  *$'\n'noglob$'\n'*) pass ;;
  *) fail "control: the reader's list of zsh's precommand modifiers holds no noglob, so the rows below ask about no word of it: [$ZSH_MODIFIERS]" ;;
esac
mpr_zsh_forms
while IFS= read -r form; do
  [ -n "$form" ] || continue
  for x in 'gh pr merge 7 --squash' "$CURL_MERGE" './ship.sh' 'git push origin HEAD:main'; do
    cmd="${form//@X@/$x}"
    if mt_is_pr_merge "$cmd" "$FEAT" && mt_runs_merge "$cmd" "$FEAT"; then pass; else fail "not read as a merge by both questions: [$cmd]"; fi
  done
done <<< "$ZSH_FORMS"
while IFS= read -r form; do
  [ -n "$form" ] || continue
  for x in 'gh pr merge 7 --squash' "$CURL_MERGE" './ship.sh' 'git push origin HEAD:main'; do
    cmd="${form//@X@/$x}"
    if mt_is_pr_merge "$cmd" "$FEAT" && mt_runs_merge "$cmd" "$FEAT"; then pass; else fail "in a group behind a word of zsh's, not read as a merge by both questions: [$cmd]"; fi
  done
done <<'ZSH_GROUPS'
repeat $(( 1 )) ( @X@ )
repeat 3 ( cd . && @X@ )
repeat 1 ( echo a; @X@ )
ZSH_GROUPS
# shellcheck source=lib/script-run-words.sh
. "$HOOK_DIR/lib/script-run-words.sh"
payload() { printf '{"tool_name":"Bash","tool_input":{"command":%s}}' "$(json "$1")"; }
while IFS= read -r form; do
  [ -n "$form" ] || continue
  form="${form//%N%/$'\n'}"
  cmd="${form//@X@/gh pr merge 7 --squash}"
  if mt_is_pr_merge "$cmd" "$FEAT" && mt_runs_merge "$cmd" "$FEAT"; then pass; else fail "a merge behind a form zsh runs was not read by both questions: [$cmd]"; fi
  cmd="${form//@X@/./x.sh}"
  if srw_may_run_script "$(payload "$cmd")"; then pass; else fail "the first filter did not pass on a script behind a form zsh runs: [$cmd]"; fi
done <<'ZSH_RUNS'
- @X@
noglob @X@
nocorrect @X@
command @X@
exec @X@
builtin command @X@
nocorrect noglob @X@
exec noglob @X@
noglob exec @X@
command -p @X@
exec -a name @X@
noglob command @X@
time @X@
coproc @X@
repeat 1 @X@
repeat 1 { @X@ }
repeat 1 { @X@; }
repeat 1; do @X@; done
repeat 1 do @X@; done
repeat 1 noglob @X@
for x (1) @X@
for x (1) { @X@ }
for x (1); do @X@; done
for x in 1; @X@
for x in 1; { @X@ }
for x in 1; do @X@; done
for ((i=0;i<1;i++)) @X@
for ((i=0;i<1;i++)) { @X@ }
foreach x (1) @X@; end
foreach x (1)%N%@X@%N%end
for x y (1 2) @X@
select x (1) @X@
while true; do @X@; break; done
if [[ -n x ]] @X@
if (( 1 )) @X@
if true; then @X@; fi
while [[ -n x ]] { @X@; break }
case x { x) @X@ ;; }
case x in x) @X@ ;; esac
() { @X@ }
() { @X@; }
() @X@
function { @X@ }
function { @X@; }
function () { @X@ }
f() { @X@ }; f
{ @X@ } always { true }
{ true } always { @X@ }
{ @X@; } always { true; }
@X@ &|
@X@ &!
true |& @X@
true &| @X@
true &! @X@
@X@ |& cat
eval @X@
nohup @X@
env @X@
\noglob @X@
"noglob" @X@
'-' @X@
if [[ -n x ]] { true } else { @X@ }
if [[ -z x ]] true; @X@
if [[ -n x ]] true || @X@
until [[ -z x ]] { @X@; break }
while (( 1 )) { @X@; break }
for x (1) { @X@; }
repeat 1 repeat 1 @X@
repeat 1 for x (1) @X@
for x (1) repeat 1 @X@
for x (1) noglob @X@
for x (1) for y (1) @X@
if [[ -n x ]] for x (1) @X@
if [[ -n x ]] noglob @X@
noglob for x (1) @X@
builtin noglob @X@
command noglob @X@
exec -a x noglob @X@
command -p noglob @X@
noglob - @X@
noglob time @X@
time noglob @X@
noglob ! @X@
noglob coproc @X@
case x { y) true ;; x) @X@ ;; }
case x in (x) @X@ ;; esac
function { @X@; } 1 2
function f { @X@ } ; f
function f g { @X@ } ; g
() { @X@ } 1
{ true }; @X@
{ true } && @X@
foreach x (1) { @X@ }
foreach x in 1; @X@; end
for x (1); @X@
for x (1) do @X@; done
while [[ -n x ]] do @X@; break; done
if [[ -n x ]] then @X@; fi
if [[ -n x ]]; then @X@; fi
nocorrect noglob - builtin command exec @X@
"nocorrect" @X@
no"glob" @X@
\nocorrect @X@
\- @X@
"-" @X@
A=1 noglob @X@
repeat $N @X@
exec -c @X@
exec -l @X@
time ( @X@ )
for x in 1 2; @X@
until [[ -z x ]] @X@
while (( 0 )) @X@
() { @X@ } &|
noglob @X@ &!
true && noglob @X@
true || nocorrect @X@
true | noglob @X@
- noglob @X@
for x (1) for y (2) { @X@ }
for x (1) if [[ -n x ]] @X@
repeat 1 { true; @X@ }
function { true; @X@ }
() { true } ; @X@
{ @X@ } always { true } &|
select x in 1; @X@
for x ( 1 2 ) @X@
case x { *) @X@ }
case x { (x|y) @X@ ;; }
noglob 2>/dev/null @X@
f g () { @X@ } ; g
function -T f { @X@ } ; f
repeat $(( 1 + 0 )) { @X@ }
case "a b" { *) @X@ }
{ true} always { @X@ }
{true } always { @X@ }
repeat $(( 1 )) @X@
repeat $(( n + 1 )) @X@
repeat $( echo 1 ) @X@
repeat `echo 1` @X@
repeat $[ 1 ] @X@
repeat $[ 1 + a[ 0 ] ] @X@
repeat "$( echo "1 " )" @X@
repeat "1 + 1" @X@
repeat ${:- 1 } @X@
repeat ( 1 ) @X@
repeat $(( 1 ))"" @X@
repeat $(( 1 )) noglob @X@
repeat $(( 1 )) repeat $[ 1 ] @X@
for x (1) repeat $(( 1 )) @X@
repeat 1 ( @X@ )
repeat $(( 1 )) ( @X@ )
repeat 3 ( cd . && @X@ )
repeat 1 ( echo a; @X@ )
repeat 1 (@X@)
repeat ( 1 ) ( @X@ )
repeat 1 repeat 1 ( @X@ )
repeat 1 ( (@X@) )
repeat 1 ( @X@ ) && echo after
time repeat 1 ( @X@ )
for x (1) ( @X@ )
for x (1) (@X@)
foreach x (1) ( @X@ ); end
for ((i=0;i<1;i++)) ( @X@ )
if [[ -n x ]] ( @X@ )
if [[ -n x ]] (@X@)
if (( 1 )) ( @X@ )
i=0; while (( i++ < 1 )) ( @X@ )
i=0; until (( i++ > 0 )) ( @X@ )
i=0; while [[ $(( i++ )) -lt 1 ]] ( @X@ )
i=0; until [[ $(( i++ )) -ge 1 ]] ( @X@ )
case x { x) ( @X@ ) ;; }
ZSH_RUNS

mpr_harness_result
