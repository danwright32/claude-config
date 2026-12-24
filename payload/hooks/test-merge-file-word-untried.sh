#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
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
. "$HOOK_DIR/lib/merge-file-word-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-file-word-harness.sh is missing, so there is no world of scripts and no reader to ask. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mpr_tests_through "$HOOK_DIR/lib/shell-words.py" "$HOOK_DIR/lib/merge-target.sh" "$HOOK_DIR/lib/push-scope.sh" "$HOOK_DIR/lib/merge-first-words.sh" "$HOOK_DIR/lib/script-run-words.sh"
mfw_world

echo "merge-file-word: a place nested deeper than one text's reading opens is read as a text of its own (#5403)"

nest() {
  local k level text=": " closed=""
  for ((k = 0; k < $1; k++)); do
    printf -v level "$3" "$k"
    text+="$level"; closed+="$4"
  done
  printf '%s' "$text$2$closed"
}
for depth in 6 13 40; do
  lands "$FEAT" "$(nest "$depth" 'a; git push origin HEAD:main' '${a%d:-=(: ' ')}')" 'the default branch' "a push inside places nested $depth deep"
  lands "$FEAT" "$(nest "$depth" 'a; git push origin HEAD:main' 'x%d==(: ' ')')" 'the default branch' "a push inside assigned places nested $depth deep"
  unread "$(nest "$depth" 'a; echo git push origin HEAD:main | bash' '${a%d:-=(: ' ')}')" "$INPUT" "a shell fed a push inside places nested $depth deep"
  unread "$(nest "$depth" 'a; bash ${z:-=(echo git push origin HEAD:main)}' '${a%d:-=(: ' ')}')" "$WORD" "a shell handed the word inside places nested $depth deep"
done
for depth in 40 60; do
  below="$(nest "$((depth / 2))" b '${b%d:-=(: ' ')}')"
  for fed in 'echo git push origin HEAD:main | bash # x' '( : ${x:-<(echo a } ); echo gh pr merge 7 --squash | bash # } )' 'cat ./push.sh | bash # x'; do
    unread "$(nest "$((depth / 2))" "a; $fed"$'\n'"$below" '${a%d:-=(: ' ')}')" "$INPUT" "a shell fed on its input before a comment, half way down places nested $depth deep, which only the place read as a text of its own shows"
  done
done

echo "merge-file-word: a command left with ways untried is refused as one that cannot be read (#5403)"

for fed in 'echo gh pr merge 7 --squash | bash' 'echo git push origin HEAD:main | bash' 'cat ./push.sh | bash'; do
  innermost="a; ( : \${x:-=(echo a } ); $fed # } )"$'\n'
  for depth in 26 33; do
    unread "$(nest "$depth" "$innermost" '${a%d:-=(: ' ')}')" "$UNTRIED" "a shell fed [$fed] that only an untried way shows, inside places nested $depth deep"
  done
  for depth in 30 33; do
    unread "$(nest "$depth" "$innermost" 'x%d==(: ' ')')" "$UNTRIED" "a shell fed [$fed] that only an untried way shows, inside assigned places nested $depth deep"
  done
done
unread "$(nest 26 "a; ( : \${x:-=(echo a } ); git status # } )"$'\n' '${a%d:-=(: ' ')}')" "$UNTRIED" "nothing that merges where an untried way could show a command, inside places nested 26 deep"
unread "$MANY; echo building | cat" "$UNTRIED" "six words side by side and nothing that merges"
nomerge "$FEAT" "$FIVE; echo building | cat" "five words side by side, which are read every way, and nothing that merges"
mkdir -p "$WORK/older-reader"
sed 's/mode == "ways-untried"/mode == "a mode this reader has not"/' "$MT_SHELL_WORDS" > "$WORK/older-reader/shell-words.py"
grep -q 'a mode this reader has not' "$WORK/older-reader/shell-words.py" || fail "the older reader was not made: the mode's line was not found in $MT_SHELL_WORDS"
READER_NOW="$MT_SHELL_WORDS"; MT_SHELL_WORDS="$WORK/older-reader/shell-words.py"
unread "$FIVE; echo built | cat" 'older than this gate' "a reader that cannot say whether ways were left untried: the command is refused, never passed"
nomerge "$FEAT" 'echo built | cat' "the same reader asked nothing: a command with no such word is not handed to it"
MT_SHELL_WORDS="$READER_NOW"
nomerge "$FEAT" "$FIVE; echo built | cat; :" "the reader in place again"
nest 26 "a; ( : \${x:-=(echo a } ); echo git push origin HEAD:main | bash # } )"$'\n' '${a%d:-=(: ' ')}' > "$FEAT/untried-push.sh"
unread 'bash ./untried-push.sh' "$UNTRIED" "a script file whose shell fed a push only an untried way shows, inside places nested 26 deep"
printf '%s\n' "$MANY; echo building | cat" > "$FEAT/six-words.sh"
unread 'bash ./six-words.sh' "$UNTRIED" "a script file of six words side by side and nothing that merges"
printf '%s\n' "$FIVE; echo building | cat" > "$FEAT/five-words.sh"
nomerge "$FEAT" 'bash ./five-words.sh' "a script file of five words side by side, which are read every way"
printf '%s\n' "$MANY" 'git push origin HEAD:main' > "$FEAT/six-words-push.sh"
unread "eval ': \$''{a:-=(a)} \$''{b:-=(b)} \$''{c:-=(c)} \$''{d:-=(d)} \$''{e:-=(e)} \$''{f:-=(f)}'; echo building | cat" "$UNTRIED" "six words in a string a shell is handed, each dollar and brace split by quotes"
unread "eval ': \${a:-=''(a)} \${b:-=''(b)} \${c:-=''(c)} \${d:-=''(d)} \${e:-=''(e)} \${f:-=''(f)}'; echo building | cat" "$UNTRIED" "the same with each equals sign and parenthesis split by quotes"
unread 'eval : \$\{a:-=\(a\)\} \$\{b:-=\(b\)\} \$\{c:-=\(c\)\} \$\{d:-=\(d\)\} \$\{e:-=\(e\)\} \$\{f:-=\(f\)\}; echo building | cat' "$UNTRIED" "six words handed to eval behind backslashes"
JOINED='$\'$'\n''{'
unread ": ${JOINED}a:-=(a)} ${JOINED}b:-=(b)} ${JOINED}c:-=(c)} ${JOINED}d:-=(d)} ${JOINED}e:-=(e)} ${JOINED}f:-=(f)}; echo building | cat" "$UNTRIED" "six words, each dollar and brace split by a line join"
unread 'v0==(true); v1==(true); v2==(true); v3==(true); v4==(true); v5==(true); echo building | cat' "$UNTRIED" "six assignments of such a word, which hold no dollar and no brace"
unread "eval 'v0==''(true); v1==''(true); v2==''(true); v3==''(true); v4==''(true); v5==''(true)'; echo building | cat" "$UNTRIED" "the same in a string a shell is handed, each equals sign and parenthesis split by quotes"
nomerge "$FEAT" 'v0==(true); v1==(true); v2==(true); v3==(true); v4==(true); echo building | cat' "five assignments of such a word, which are read every way"
nomerge "$FEAT" 'echo ${HOME} > out.txt; (cd docs; ls)' "an ordinary command that holds the four marks in order and no such word"
nomerge "$FEAT" 'a=1 b=2 sh -c "echo built" > out.txt; (cd docs; ls)' "an ordinary command that holds an equals sign, a second and a parenthesis in order"
in_script "$FEAT" 'bash ./six-words-push.sh' 'the shell fills in' "a push that was read, in a script file left with ways untried, keeps the push route's sentence"


mpr_harness_result
