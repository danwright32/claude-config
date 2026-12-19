#!/usr/bin/env bash
# Tests for a merge or a push behind a word only zsh reads in front of a command: its precommand
# modifiers, repeat and its count, and the head of a short form (claude-config#3772).
#
# Run: bash ~/.claude/hooks/test-merge-push-route-zsh.sh
#
# The reader's answers, and every merge gate the hooks block registers handed such a push as a hook
# payload, in the world the rows of test-merge-push-route.sh leave (lib/merge-push-route-harness.sh,
# mpr_world). Each form of ZSH_FORMS handed to every merge gate is test-merge-push-route-zsh-gates.sh
# and -zsh-gates-push.sh.
#
# test-merge-push-route.sh held every case of this reading, 3,769 checks, until on 2026-12-04 it took
# 752 s on GitHub's runners (725 s on this Mac), past the 600 s line the suite cost guard draws at
# half of run-all-tests.sh's 1,200 second wall limit (claude-config#3575, L315). Its sections are now
# six suites, dealt by their measured cost: test-merge-push-route.sh itself (the reader's answers),
# -gates and -gates-front (the rows of every merge gate the hooks block registers), and -zsh,
# -zsh-gates and -zsh-gates-push (a word only zsh reads in front of a command; the last two hand
# every merge gate each form of it). Every check is as it was, and a comment saying "above" or
# "below" means in whichever of the six holds it. The world they all run in, the throwaway
# repositories and script files and the gates' stand ins, is lib/merge-push-route-harness.sh.

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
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

echo "merge-push-route: a merge or a push behind a word only zsh reads in front of a command (#3772)"

# A session's commands run in zsh, which runs a command behind its precommand modifiers, behind
# repeat and its count, and behind the head of a short form. The modifiers are taken from the
# reader's own list of them, so a word added there is asked about by every row below.
mpr_zsh_words
case $'\n'"$ZSH_MODIFIERS"$'\n' in
  *$'\n'noglob$'\n'*) pass ;;
  *) fail "control: the reader's list of zsh's precommand modifiers holds no noglob, so the rows below ask about no word of it: [$ZSH_MODIFIERS]" ;;
esac
# Each modifier in front of a command, then one of each kind of short form, then a group in
# parentheses behind a count and behind a short form's head, with @X@ where the command goes.
mpr_zsh_forms
# The reader's two questions: a merge, a merge by curl, a merging script and a push to the default
# branch are each read behind every one of them.
while IFS= read -r form; do
  [ -n "$form" ] || continue
  for x in 'gh pr merge 7 --squash' "$CURL_MERGE" './ship.sh' 'git push origin HEAD:main'; do
    cmd="${form//@X@/$x}"
    if mt_is_pr_merge "$cmd" "$FEAT" && mt_runs_merge "$cmd" "$FEAT"; then pass; else fail "not read as a merge by both questions: [$cmd]"; fi
  done
done <<< "$ZSH_FORMS"
# A group in parentheses behind `repeat` and its count, or behind a short form's head, is a
# subshell zsh runs, so what stands in it is read as it is in a group typed bare: behind a count
# that holds blanks, after a cd in the group and after another command of the group too.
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
# The first filter decides whether the reader is started for a script file at all.
# shellcheck source=lib/script-run-words.sh
. "$HOOK_DIR/lib/script-run-words.sh"
payload() { printf '{"tool_name":"Bash","tool_input":{"command":%s}}' "$(json "$1")"; }
# Every form zsh 5.9 parses (asked with `zsh -n`, which reads a command and runs nothing) and runs
# the command behind: a merge behind each is read by both questions, and a script behind each is
# passed on by the first filter. %N% stands for a line break.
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
# A runner's count or duration is one word as the shell cuts it, with the blanks an arithmetic
# expansion, a substitution, a ${ } or a quoted string holds. timeout is asked apart from the
# forms above because zsh was not asked about a program this Mac may not hold.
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
# A count whose end cannot be told is not passed over as far as its first blank, with the rest
# taken for a command of another name: every word behind its first may be where the command
# begins, so a merge, a merging script or a push to the default branch standing there is read.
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
# Each word behind such a count is read as a text of its own, never joined with the others: a
# quote the count holds pairs with no quote of the command, so a word of the command written in
# quotes with a blank in it hides nothing that stands in front of it. The same command with no
# such word is read behind the same counts.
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
# The reader itself: a quoted word behind such a count is read with each start as its own text,
# and a caller that asks what the runner hands on is given no string, with the reason it gives
# for words it cannot cut. A cd among the starts may be the command or a word of another, and no
# reading follows it: the command after it is given in the folder it was typed in, as it is
# behind timeout. Behind a count that can be read a cd moves as ever.
out="$(python3 "$WORK/zsh-words.py" "$HOOK_DIR/lib/shell-words.py" past untold 2>&1)"
if [ "$out" = "['\"1 \" ] echo \"a b\"', '\" ] echo \"a b\"', '] echo \"a b\"', 'echo \"a b\"', '\"a b\"', 'b\"'] True [['/own'], ['/own'], ['/own'], ['/x']]" ]; then pass
else fail "the reader did not read each word behind a count whose end cannot be told as a text of its own, or gave a string or another reason for the runner, or followed a cd behind such a count: $out"; fi
# What merges nothing behind such a count is no merge.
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
# zsh opens a group at a { with its command glued to it, where a command can start. A merge and
# a push to the default branch glued to one are each read by both questions.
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
# The word in front is read through, never taken for a merge itself: what merges nothing behind it
# is no merge.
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
# Behind a modifier zsh opens no subshell: handed `noglob ( print ran )` it prints nothing and
# answers that it found no command of that name. The group there is read as that command's word.
nomerge "$FEAT" 'noglob ( gh pr merge 7 )' "a group in parentheses behind a modifier, which zsh runs nothing of"
# A brace opens a group only where a command can start. Standing as an argument of a command, it
# and every other word zsh reads in front of a command are words that command is handed, and what
# follows them is no merge.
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
ZSH_ARGUMENTS
# print is zsh's own, and in bash whatever program of that name is on the path. It is not one of
# the programs known to run none of their words, so a merge's bare words behind it are refused
# by name (claude-config#5432).
if mt_is_pr_merge 'print -r -- { gh pr merge 7' "$FEAT" && mt_api_merge_untold 'print -r -- { gh pr merge 7' \
  && holds "$MT_API_WHY" "handed to print"; then pass
else fail "a merge's bare words behind print, a program not known to run none of its words, were not refused by name: $MT_API_WHY"; fi
# The same brace where a command can start still opens a group, so the merge inside it is read.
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
# A brace that is the value of a runner's option, or part of a word a command is handed, cuts no
# command in two: the merge or the push it stands in is read whole.
while IFS= read -r c; do
  [ -n "$c" ] || continue
  if mt_is_pr_merge "$c" "$FEAT" && mt_runs_merge "$c" "$FEAT"; then pass; else fail "a merge or a push with a brace among its own words was not read by both questions: [$c]"; fi
done <<'ZSH_BRACE_WORDS'
echo 7 | xargs -I {} gh pr merge {}
find . -name x -exec gh pr merge 7 {} +
{ git push origin {main,dev} }
ZSH_BRACE_WORDS
# A cd behind a word that leaves it running in the shell moves the commands after it, so the script
# run next is the one in the folder changed into.
for c in "noglob cd $FEAT; ./ship.sh" "builtin cd $FEAT && ./ship.sh" "repeat 1 cd $FEAT; ./ship.sh" "repeat \$(( 1 )) cd $FEAT; ./ship.sh"; do
  if mt_is_pr_merge "$c" "$OWN" && mt_runs_merge "$c" "$OWN"; then pass; else fail "a merging script run after a cd behind a word of zsh's was not read as a merge by both questions: [$c]"; fi
done
# Behind a count whose end cannot be told a cd's words may be the command or an argument of
# another, and no reading follows them: the script run after them is read in the folder the
# command was typed in. What merges nothing there passes.
c="repeat \$[ 1 + \"0\" ] echo cd $OWN; ./ship.sh"
if mt_is_pr_merge "$c" "$FEAT" && mt_runs_merge "$c" "$FEAT"; then pass; else fail "a merging script run after an echo of a cd's words behind a count whose end cannot be told was not read as a merge by both questions: [$c]"; fi
nomerge "$OWN" "repeat \$[ 1 + \"0\" ] cd $FEAT; git status" "a status after a cd behind a count whose end cannot be told"
mpr_write_quiet_script
nomerge "$OWN" "repeat \$[ 1 + \"0\" ] ./quiet.sh \"a b\"" "a script that merges nothing, handed a quoted word behind a count whose end cannot be told"
# A cd in a group behind `repeat` and its count, or behind a short form's head, moves the commands
# of that group as it does in a group typed bare, and none after the group.
for c in "repeat 1 ( cd $FEAT; ./ship.sh )" "for x (1) ( cd $FEAT && ./ship.sh )" "repeat 1 ( cd $FEAT; ./ship.sh ); ./quiet.sh"; do
  if mt_is_pr_merge "$c" "$OWN" && mt_runs_merge "$c" "$OWN"; then pass; else fail "a merging script run after a cd in a group behind a word of zsh's was not read as a merge by both questions: [$c]"; fi
done
nomerge "$FEAT" "repeat 1 ( cd $OWN; ./quiet.sh )" "a script that merges nothing, run after a cd in a group behind repeat"
nomerge "$OWN" "repeat 1 ( cd $FEAT; git status ); ./quiet.sh" "a script that merges nothing, run after a group behind repeat that holds a cd"
# The reader itself: told to pass coproc over it reads through every word, asked for nothing it
# reads through every word too, `repeat` and the short forms with the modifiers
# (claude-config#4597), and asked for names it reads each as the command's own name.
out="$(python3 "$WORK/zsh-words.py" "$HOOK_DIR/lib/shell-words.py" past 2>&1)"
if [ "$out" = "['gh pr merge 7', 'git push', 'gh pr view 7', './ship.sh'] ['/x', '/x', '/x', '/x', None, None] ['{ true ', '} always ', '{ git status ', '}'] ['-', 'builtin', 'nocorrect', 'noglob', 'repeat']" ]; then pass
else fail "the reader, told to pass coproc over, did not read through zsh's words in front of a command: $out"; fi
out="$(python3 "$WORK/zsh-words.py" "$HOOK_DIR/lib/shell-words.py" name 2>&1)"
if [ "$out" = "['gh pr merge 7', 'git push', 'gh pr view 7', './ship.sh'] ['/x', '/x', '/x', '/x', None, None] ['{ true ', '} always ', '{ git status ', '}'] ['-', 'builtin', 'nocorrect', 'noglob', 'repeat']" ]; then pass
else fail "#4597 the reader, asked for nothing, did not read through zsh's words in front of a command: $out"; fi
out="$(python3 "$WORK/zsh-words.py" "$HOOK_DIR/lib/shell-words.py" names 2>&1)"
if [ "$out" = "['noglob gh pr merge 7', 'repeat 2 git push', 'for x (1) gh pr view 7', '- ./ship.sh'] [None, None, None, None, None, None] ['{ true } always { git status }'] []" ]; then pass
else fail "the reader, asked for the modifiers as names, read through zsh's words in front of a command: $out"; fi
# Which modifiers leave a cd behind them moving the shell is zsh's own answer, written out here
# for every word of the reader's list: handed `true; WORD cd /usr; pwd`, zsh prints /usr for the
# words marked moves and not for the others. So a word dropped from the ones the reader reads a cd
# behind, a word added to them, and a modifier added to the list with no answer written here each
# fail; so does a word the reader reads a cd behind that is no modifier of its list.
out="$(python3 "$WORK/zsh-words.py" "$HOOK_DIR/lib/shell-words.py" past in-shell 2>&1)"
if [ "$out" = "-:moves builtin:moves command:stays exec:stays nocorrect:moves noglob:moves []" ]; then pass
else fail "the reader does not read a cd as moving the shell behind exactly the modifiers zsh leaves one moving it behind, or reads one behind a word that is no modifier of its list (the last field): $out"; fi
# The zsh gate judges by the same list: it holds none of its own, and refuses zsh's log builtin
# behind every modifier of the list but command, behind which the program runs.
if grep -q 'sw\.ZSH_MODIFIERS' "$HOOK_DIR/zsh_builtin_gate.py" && ! grep -Eq '"(noglob|nocorrect)"' "$HOOK_DIR/zsh_builtin_gate.py"; then pass
else fail "zsh_builtin_gate.py does not take zsh's precommand modifiers from the reader's list, or holds a list of its own"; fi
while IFS= read -r w; do
  [ -n "$w" ] || continue
  payload "$w log show --last 1m" | SHELL=/bin/zsh python3 "$HOOK_DIR/zsh_builtin_gate.py" >/dev/null 2>&1; rc=$?
  case "$w" in command) want=0 ;; *) want=3 ;; esac
  if [ "$rc" -eq "$want" ]; then pass; else fail "zsh_builtin_gate.py answered $rc, not $want, for zsh's log builtin behind [$w]"; fi
done <<< "$ZSH_MODIFIERS"
# With no python3 the crude reading passes over the same words in front of a script: its list is
# held to the reader's here.
while IFS= read -r w; do
  [ -n "$w" ] || continue
  out="$(nopy_answer "$FEAT" "$w ./pushmain.sh")"
  case "$out" in "untold "*"script file"*) pass ;; *) fail "with no python3, a script that pushes to main behind [$w] was not refused: $out" ;; esac
done <<< "$ZSH_MODIFIERS"$'\n''repeat 1'$'\n''repeat $(( 1 ))'
out="$(nopy_answer "$FEAT" 'noglob ./pushown.sh')"
if [ "$out" = passed ]; then pass; else fail "with no python3, a script that pushes the branch to its own name behind noglob was refused: $out"; fi
# The pieces that answer is made of, each asked alone, so a shell that reads one of them another
# way names it. Each failure prints what was read.
for c in 'repeat $(( 1 )) ./pushmain.sh' 'repeat $[ 1 ] ./pushmain.sh' 'timeout $(( 60 )) ./pushmain.sh' 'timeout $[ 60 ] ./pushmain.sh'; do
  srw_may_run_script "$(payload "$c")"; rc=$?
  if [ "$rc" -eq 0 ] && [ "$SRW_NAMED" = direct ]; then pass; else fail "the first filter alone did not answer that a script is run behind a count or a duration that holds a blank: [$c]: exit $rc, named [$SRW_NAMED]"; fi
done
srw_may_run_script "$(payload 'repeat 3 echo hi')"; rc=$?
if [ "$rc" -eq 1 ] && [ -z "$SRW_NAMED" ]; then pass; else fail "control: the first filter alone answered that a script is run by [repeat 3 echo hi]: exit $rc, named [$SRW_NAMED]"; fi
# The count pattern alone, on a count opened by one character of its set: it reaches the last
# blank, where the last word begins. The texts are as a payload holds them.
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
# The count's end alone: the place of the first word behind the count in the command's words cut
# at blanks, a colon, and that word.
count_ends() {  # $1 = a command that opens on repeat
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
# Through every merge gate: what merges nothing behind a word passes, and the forms whose words
# are hardest to read are answered as the same command typed bare. A merge, a merge by curl, a
# merging script and a push to the default branch behind each form of ZSH_FORMS, handed to every
# merge gate, are the rows of test-merge-push-route-zsh-gates.sh and -zsh-gates-push.sh, and the
# first holds the control that
# block-red-merge.sh refuses the merge of a red pull request typed bare, which the gh rows below
# are compared with too.
while IFS= read -r h; do
  [ -n "$h" ] || continue
  for c in 'noglob ls' 'repeat 3 echo x' 'nocorrect git status' 'noglob git push origin feature' 'noglob gh pr view 7' 'for x (1 2) echo $x' \
    'repeat 3 echo hi' 'repeat $(( 2 )) print x' 'repeat "2" echo hi' 'timeout $(( 60 )) ls' 'repeat 2 ( echo hi )' 'for x (1) ( ls )'; do
    out="$(gate "$h" "$FEAT" "$c")"
    if refused "$out"; then fail "control: $h refused a command that merges nothing behind a word of zsh's: [$c]: $out"; else pass; fi
  done
  # A cd in a group behind `repeat` and its count: the script run in the group is the one in the
  # folder changed into, as in the same group typed bare.
  out="$(gate "$h" "$OWN" "repeat 1 ( cd $FEAT; ./ship.sh )")"
  if refused "$out"; then pass; else fail "$h passed a merging script run after a cd in a group behind repeat and its count: $out"; fi
  # Behind a count whose end cannot be told and holds a quote, with a quoted word holding a
  # blank behind the command and with none: answered as the same command typed bare, and what
  # merges nothing behind such a count passes.
  for x in 'gh pr merge 7 --squash -t "a b"' 'gh pr merge 7 --squash --subject "a b"' "$CURL_MERGE -H \"X-Note: a b\"" './ship.sh "a b"' 'git push origin HEAD:main -o "a b"' \
    'gh pr merge 7 --squash' './ship.sh' 'git push origin HEAD:main'; do
    out="$(gate "$h" "$FEAT" "$x")"
    if refused "$out"; then bare=refused; else bare=passed; fi
    case "$x" in
      gh*) ;;
      *) if [ "$bare" = refused ]; then pass; else fail "control: $h passed [$x] typed bare: $out"; fi ;;
    esac
    for form in 'repeat $[ "1 " ] @X@' 'repeat $[ 1 + "2 -2" ] @X@' 'timeout $[ 60 + "2 -2" ] @X@'; do
      cmd="${form//@X@/$x}"
      out="$(gate "$h" "$FEAT" "$cmd")"
      if refused "$out"; then got=refused; else got=passed; fi
      if [ "$got" = "$bare" ]; then pass; else fail "$h $got [$cmd] and $bare the same command typed bare: $out"; fi
    done
  done
  for c in 'repeat $[ "1 " ] echo "a b"' 'repeat $[ 1 ] echo hi'; do
    out="$(gate "$h" "$FEAT" "$c")"
    if refused "$out"; then fail "control: $h refused an echo behind a count in brackets: [$c]: $out"; else pass; fi
  done
  # A merging script run after an echo of a cd's words behind such a count is read in the folder
  # the command was typed in.
  out="$(gate "$h" "$FEAT" "repeat \$[ 1 + \"0\" ] echo cd $OWN; ./ship.sh")"
  if refused "$out"; then pass; else fail "$h passed a merging script run after an echo of a cd's words behind a count whose end cannot be told: $out"; fi
  out="$(gate "$h" "$OWN" "repeat \$[ 1 + \"0\" ] ./quiet.sh \"a b\"")"
  if refused "$out"; then fail "control: $h refused a script that merges nothing, handed a quoted word behind a count whose end cannot be told: $out"; else pass; fi
  # A brace or another of the words standing as an argument of a command opens nothing.
  for c in 'echo { gh pr merge 7 }' 'echo noglob gh pr merge 7' 'git commit -m "repeat 1 gh pr merge 7"' 'echo for x (1) gh pr merge 7' \
    "printf '%s\n' function { gh pr merge 7; }" 'grep { gh pr merge 7 } notes.txt' 'echo { git push origin HEAD:main }' 'echo { ./ship.sh }'; do
    out="$(gate "$h" "$FEAT" "$c")"
    if refused "$out"; then fail "$h refused a command for a merge named only in its arguments: [$c]: $out"; else pass; fi
  done
  # A push to the default branch glued to the brace that opens a group is the push typed bare.
  for c in '{ true } always {git push origin HEAD:main }' 'if [[ -z x ]] { true } else {git push origin HEAD:main }'; do
    out="$(gate "$h" "$FEAT" "$c")"
    if refused "$out"; then pass; else fail "$h passed a push to the default branch glued to the brace that opens a group: [$c]: $out"; fi
  done
done <<< "$merge_gates"

mpr_harness_result
