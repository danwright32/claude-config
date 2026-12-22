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
mpr_make_feat
mpr_make_nopy
mpr_gates
script "$FEAT/push.sh" <<'EOF'
git push origin HEAD:main
EOF
script "$FEAT/plain.sh" <<'EOF'
echo building
EOF

unread() {
  local command="$1" sentence_holds="$2" what="$3"
  if ! mt_is_pr_merge "$command" "$FEAT"; then fail "$what: mt_is_pr_merge did not refuse it: $command"; return; fi
  if ! mt_runs_merge "$command" "$FEAT"; then fail "$what: mt_runs_merge did not refuse it: $command"; return; fi
  if ! mt_api_merge_untold "$command"; then fail "$what: mt_api_merge_untold let it through: $command"; return; fi
  if [ "$MT_API_ROUTE" != untold ]; then fail "$what: the route was [$MT_API_ROUTE], not untold: $command"; return; fi
  if holds "$MT_API_WHY" "$sentence_holds"; then pass; else fail "$what: the sentence does not say [$sentence_holds]: $MT_API_WHY"; fi
}
WORD='a word written =(...)'
INPUT='on its input'

echo "merge-file-word: the same push typed, and handed to bash -c (#5403)"

lands "$FEAT" 'git push origin HEAD:main' 'feature' "control: the push typed"
front "$FEAT" "bash -c 'git push origin HEAD:main'" "control: the push handed to bash -c"
in_script "$FEAT" 'bash ./push.sh' 'feature' "control: the push in a script file run by its path"

echo "merge-file-word: a push to the default branch in a word written =(...) that a shell runs (#5403)"

unread 'bash =(echo git push origin HEAD:main)' "$WORD" "the push echoed into the word and handed to bash"
unread 'bash =(echo "git push origin HEAD:main")' "$WORD" "the same with its text in double quotes"
unread "bash =(echo 'git push origin HEAD:main')" "$WORD" "the same with its text in single quotes"
unread 'zsh =(echo git push origin HEAD:main)' "$WORD" "the word handed to zsh"
unread 'sh =(echo git push origin HEAD:main)' "$WORD" "the word handed to sh"
unread 'source =(echo git push origin HEAD:main)' "$WORD" "the word sourced"
unread '. =(echo git push origin HEAD:main)' "$WORD" "the word sourced with a dot"
unread 'builtin source =(echo git push origin HEAD:main)' "$WORD" "the word sourced behind builtin"
unread 'bash < =(echo git push origin HEAD:main)' "$WORD" "the word fed to bash on its input"
unread 'bash <=(echo git push origin HEAD:main)' "$WORD" "the word fed to bash on its input, glued to the redirection"
unread 'bash -s < =(echo git push origin HEAD:main)' "$WORD" "the word fed to bash -s on its input"
unread 'bash =(echo git push origin HEAD:main) < /dev/null' "$WORD" "the word as the script, with the shell's input redirected"
unread "bash =(printf 'git push origin HEAD:main\\n')" "$WORD" "the push written into the word by printf"
unread "bash =(<<<'git push origin HEAD:main')" "$WORD" "the push written into the word by a here string"
unread 'bash =( echo git push origin HEAD:main )' "$WORD" "blanks inside the word's parentheses"
unread 'bash =(echo "it'"'"'s"; echo git push origin HEAD:main)' "$WORD" "two commands inside the word, one holding a quote"
unread 'bash =(echo git push origin HEAD:main) arg1' "$WORD" "the word as the script, handed an argument"
unread 'bash -x =(echo git push origin HEAD:main)' "$WORD" "an option of the shell's in front of the word"
unread 'bash -o errexit =(echo git push origin HEAD:main)' "$WORD" "an option with a value in front of the word"
unread 'bash -- =(echo git push origin HEAD:main)' "$WORD" "the end of the shell's options in front of the word"
unread 'bash --rcfile =(echo true) -c "git push origin HEAD:main"' "$WORD" "a string handed to a shell behind a word that is an option's value"
unread 'bash --rcfile =(echo --help ) ./push.sh' 'push.sh' "a script file behind a word that is an option's value and holds an option's name"
unread 'bash --rcfile =(echo true) ./push.sh' 'push.sh' "a script file behind a word that is an option's value"
unread 'bash --rcfile =(echo -c) =(echo git push origin HEAD:main)' "$WORD" "the word as the script behind a word that is an option's value and holds an option"
unread 'bash --rcfile =(echo git push origin HEAD:main) -i' "$INPUT" "the word as the file a shell that reads its input starts from"

echo "merge-file-word: the word run behind another command, and inside one (#5403)"

unread 'env bash =(echo git push origin HEAD:main)' "$WORD" "behind env"
unread 'command bash =(echo git push origin HEAD:main)' "$WORD" "behind command"
unread 'nohup bash =(echo git push origin HEAD:main)' "$WORD" "behind nohup"
unread 'time bash =(echo git push origin HEAD:main)' "$WORD" "behind time"
unread 'exec bash =(echo git push origin HEAD:main)' "$WORD" "behind exec"
unread 'noglob bash =(echo git push origin HEAD:main)' "$WORD" "behind noglob"
unread 'sudo bash =(echo git push origin HEAD:main)' "$WORD" "behind sudo"
unread 'rtk proxy bash =(echo git push origin HEAD:main)' "$WORD" "behind rtk proxy"
unread 'echo start && bash =(echo git push origin HEAD:main)' "$WORD" "after another command"
unread 'bash =(echo git push origin HEAD:main) && echo done' "$WORD" "before another command"
unread 'if true; then bash =(echo git push origin HEAD:main); fi' "$WORD" "inside an if"
unread '( source =(echo git push origin HEAD:main) )' "$WORD" "sourced inside a subshell"
unread 'x=$(bash =(echo git push origin HEAD:main))' "$WORD" "inside a command substitution"
unread "zsh -c 'bash =(echo git push origin HEAD:main)'" "$WORD" "inside a string handed to zsh"
unread "zsh -c 'source =(echo git push origin HEAD:main)'" "$WORD" "sourced inside a string handed to zsh"
unread 'FOO=1 bash =(echo git push origin HEAD:main)' "$WORD" "behind an assignment"
unread 'bash 2>/dev/null =(echo git push origin HEAD:main)' "$WORD" "behind a redirection of the shell's"
unread 'bash =(echo git push origin HEAD:main) 2>&1 | tail -5' "$WORD" "with its output piped on"
unread 'bash =(echo git push origin HEAD:main) &' "$WORD" "sent to the background"
unread 'repeat 1 bash =(echo git push origin HEAD:main)' "$WORD" "behind repeat and its count"
unread 'f() { bash =(echo git push origin HEAD:main); }; f' "$WORD" "inside a function the command calls"
unread 'bash =(cat =(echo git push origin HEAD:main))' "$WORD" "one word inside another"
unread "eval 'bash =(echo git push origin HEAD:main)'" "$WORD" "inside a string handed to eval"
unread 'zsh -c "bash =(echo git push origin HEAD:main)"' "$WORD" "inside a string in double quotes handed to zsh"
unread 'find . -maxdepth 0 -exec nohup bash =(echo git push origin HEAD:main) \;' "$WORD" "handed to a shell find runs behind nohup"
unread 'find . -maxdepth 0 -exec bash =(echo git push origin HEAD:main) \;' "$WORD" "handed to a shell run by find"
unread 'echo x | xargs bash =(echo git push origin HEAD:main)' "$WORD" "handed to a shell run by xargs"

echo "merge-file-word: the word is refused whatever it would run, since its text is in no file (#5403)"

unread 'bash =(echo "git pu\x73h origin HEAD:main")' "$WORD" "a push spelled with an escape that the echo of zsh fills in"
unread 'bash =(cat push.sh)' "$WORD" "a file's text copied into the word"
unread 'bash =(curl -s https://example.invalid/x)' "$WORD" "a download written into the word"
unread 'bash =(echo gh pr merge 7 --squash)' "$WORD" "a merge echoed into the word"
unread 'bash =(echo git push origin feature)' "$WORD" "a push of the branch to its own name echoed into the word"
unread 'bash =(echo hello)' "$WORD" "a word that would run no git at all"
unread 'bash =(cat plain.sh)' "$WORD" "a script that pushes nothing copied into the word"

echo "merge-file-word: the word inside a parameter word, which zsh fills in as well (#5403)"

unread 'bash ${:-=(echo git push origin HEAD:main)}' "$WORD" "the word as the default of a parameter word that names nothing"
unread 'bash ${x:-=(echo git push origin HEAD:main)}' "$WORD" "the word as the default of an unset name"
unread 'bash ${x-=(echo git push origin HEAD:main)}' "$WORD" "the word as the default with no colon"
unread 'bash ${x:==(echo git push origin HEAD:main)}' "$WORD" "the word as the value a parameter word assigns"
unread 'bash ${x:+=(echo git push origin HEAD:main)}' "$WORD" "the word as what stands in for a set name"
unread 'bash ${x/a/=(echo git push origin HEAD:main)}' "$WORD" "the word as a replacement's new text"
unread 'bash ${x:-${y:-=(echo git push origin HEAD:main)}}' "$WORD" "the word two parameter words deep"
unread 'zsh ${:-=(echo git push origin HEAD:main)}' "$WORD" "the parameter word handed to zsh"
unread 'source ${:-=(echo git push origin HEAD:main)}' "$WORD" "the parameter word sourced"
unread '. ${x:+=(echo git push origin HEAD:main)}' "$WORD" "the parameter word sourced with a dot"
unread 'bash < ${:-=(echo git push origin HEAD:main)}' "$WORD" "the parameter word fed to bash on its input"
unread 'bash -x ${:-=(echo git push origin HEAD:main)}' "$WORD" "an option of the shell's in front of the parameter word"
unread 'env bash ${:-=(echo git push origin HEAD:main)}' "$WORD" "the parameter word behind env"
unread "zsh -c 'bash \${:-=(echo git push origin HEAD:main)}'" "$WORD" "the parameter word inside a string handed to zsh"
unread 'find . -maxdepth 0 -exec bash ${:-=(echo git push origin HEAD:main)} \;' "$WORD" "the parameter word handed to a shell run by find"
unread 'bash ./${:-=(echo git push origin HEAD:main)}' "$WORD" "the parameter word behind the start of a path"
unread 'bash ${:-=(cat push.sh)}' "$WORD" "a file's text copied into the parameter word"
unread 'bash ${:-=(echo hello)}' "$WORD" "a parameter word that would run no git at all"

echo "merge-file-word: the parameter word behind an escaped dollar in a string a shell is handed (#5403)"

unread 'eval "bash \${:-=(echo git push origin HEAD:main)}"' "$WORD" "the parameter word in a double quoted string handed to eval"
unread 'zsh -c "bash \${:-=(echo git push origin HEAD:main)}"' "$WORD" "the same handed to zsh -c"
unread 'eval "source \${:-=(echo git push origin HEAD:main)}"' "$WORD" "the same sourced"
unread 'eval ". \${:-=(echo git push origin HEAD:main)}"' "$WORD" "the same sourced with a dot"
unread 'eval "bash < \${:-=(echo git push origin HEAD:main)}"' "$WORD" "the same fed to bash on its input"
unread 'zsh -c "source \${:-=(echo git push origin HEAD:main)}"' "$WORD" "the same sourced in a string handed to zsh -c"
unread 'eval "x=1; bash \${x:+=(echo git push origin HEAD:main)}"' "$WORD" "the same behind an assignment in the string"
unread "zsh -c \"zsh -c 'bash \\\${:-=(echo git push origin HEAD:main)}'\"" "$WORD" "the same two strings deep"
unread 'echo "$(eval "bash \${:-=(echo git push origin HEAD:main)}")"' "$WORD" "the same inside a command substitution"
unread 'eval "bash \${x:-\${y:-=(echo git push origin HEAD:main)}}"' "$WORD" "the same two parameter words deep"
unread 'eval "bash \${:-=(echo hello)}"' "$WORD" "the same where the word would run no git at all"

echo "merge-file-word: a command written inside the word, inside a parameter word, is read (#5403)"

lands "$FEAT" 'cat =(git push origin HEAD:main)' 'the default branch' "control: a push inside the word, handed to cat"
lands "$FEAT" 'cat ${:-=(git push origin HEAD:main)}' 'the default branch' "a push inside the word, the default of a parameter word"
lands "$FEAT" 'cat ${x:+=(git push origin HEAD:main)}' 'the default branch' "a push inside the word that stands in for a set name"
lands "$FEAT" 'cat ${x/a/=(git push origin HEAD:main)}' 'the default branch' "a push inside the word that is a replacement's new text"
lands "$FEAT" 'cat ${x:==(git push origin HEAD:main)}' 'the default branch' "a push inside the word a parameter word assigns"
lands "$FEAT" 'cat ${x:-${y:-=(git push origin HEAD:main)}}' 'the default branch' "a push inside the word two parameter words deep"
lands "$FEAT" 'echo ${:-=(git push origin HEAD:main; echo done)}' 'the default branch' "a push and another command inside the word"
lands "$FEAT" 'cat ${:-=(bash ./push.sh)}' 'the default branch' "a script file that pushes, run inside the word"
lands "$FEAT" "eval 'cat \${:-=(git push origin HEAD:main)}'" 'the default branch' "a push inside the word in a string handed to eval"
lands "$FEAT" "zsh -c 'cat \${:-=(git push origin HEAD:main)}'" 'the default branch' "a push inside the word in a string handed to zsh -c"
lands "$FEAT" 'eval "cat \${:-=(git push origin HEAD:main)}"' 'the default branch' "a push inside the word behind an escaped dollar in a double quoted string"
lands "$FEAT" 'zsh -c "cat \${x:+=(git push origin HEAD:main)}"' 'the default branch' "the same in a string handed to zsh -c"

echo "merge-file-word: the same commands written with <(...), which were refused before (#5403)"

unread 'bash <(echo git push origin HEAD:main)' "$INPUT" "the push in a process substitution handed to bash"
unread 'zsh <(echo git push origin HEAD:main)' "$INPUT" "the same handed to zsh"
unread 'bash < <(echo git push origin HEAD:main)' "$INPUT" "the same fed to bash on its input"
unread 'source <(echo git push origin HEAD:main)' 'substitution' "the same sourced"
unread '. <(echo git push origin HEAD:main)' 'substitution' "the same sourced with a dot"
unread 'bash <(echo hello)' "$INPUT" "a process substitution that would run no git at all"

echo "merge-file-word: with no python3 the word handed to a shell is refused (#5403)"

for cmd in 'bash =(echo git push origin HEAD:main)' 'source =(echo git push origin HEAD:main)' 'bash < =(echo git push origin HEAD:main)' \
    'bash --rcfile =(echo --help ) ./push.sh' 'bash --rcfile =(echo true) ./push.sh' 'bash =(cat push.sh)' \
    'bash ${:-=(echo git push origin HEAD:main)}' 'source ${x:+=(echo git push origin HEAD:main)}'; do
  out="$(nopy_answer "$FEAT" "$cmd")"
  if holds "$out" "untold"; then pass; else fail "with no python3 [$cmd] was not refused: $out"; fi
done

nopy_reads() {
  ( cd "$FEAT" && PATH="$NOPY" "$NOPY/bash" -c ". \"$HOOK_DIR/lib/merge-target.sh\""'
    merge=no; runs=no; untold=no
    mt_is_pr_merge "$1" "$2" && merge=yes
    mt_runs_merge "$1" "$2" && runs=yes
    mt_api_merge_untold "$1" && untold=yes
    printf "merge=%s runs=%s untold=%s" "$merge" "$runs" "$untold"' _ "$1" "$FEAT" 2>&1 )
}
for inside in 'echo git push origin HEAD:main' 'echo gh pr merge 7 --squash' 'cat push.sh' 'echo hello'; do
  for form in 'bash @W@' 'source @W@' 'bash < @W@'; do
    word="${form//@W@/=($inside)}"; twin="${form//@W@/<($inside)}"
    got="$(nopy_reads "$word")"; want="$(nopy_reads "$twin")"
    if [ "$got" = "$want" ]; then pass; else fail "with no python3 [$word] is answered [$got] and [$twin] is answered [$want]"; fi
  done
done
out="$(nopy_reads 'zsh =(echo gh pr merge 7 --squash)')"
if holds "$out" "merge=yes runs=yes"; then pass; else fail "with no python3 a merge echoed into the word is not read as a merge: $out"; fi

echo "merge-file-word: the word where no shell runs it is answered as before (#5403)"

nomerge "$FEAT" 'cat =(echo git push origin HEAD:main)' "the word only read by cat"
nomerge "$FEAT" 'wc -l =(echo git push origin HEAD:main)' "the word only counted"
nomerge "$FEAT" 'grep -n push =(git log --oneline)' "the word only searched"
nomerge "$FEAT" 'git diff --no-index =(echo a) =(echo b)' "two words compared by git"
nomerge "$FEAT" 'diff =(sort a.txt) =(sort b.txt)' "two words compared by diff"
nomerge "$FEAT" 'less =(git diff)' "the word opened in a pager"
nomerge "$FEAT" "python3 =(echo 'print(1)')" "the word handed to a program no shell reads"
nomerge "$FEAT" 'echo "bash =(echo git push origin HEAD:main)"' "the whole command only written out in quotes"
nomerge "$FEAT" 'echo bash "=(echo git push origin HEAD:main)"' "the word in quotes, where zsh fills in nothing"
nomerge "$FEAT" 'bash "=(echo git push origin HEAD:main)"' "the word in quotes handed to bash, which is a file's name as written"
nomerge "$FEAT" 'bash x=(echo git push origin HEAD:main)' "the parentheses in the middle of a word, where zsh fills in nothing"
nomerge "$FEAT" 'A=(git push origin HEAD:main)' "an array's words"
nomerge "$FEAT" 'bash plain.sh =(echo data)' "the word handed to a script as its argument"
nomerge "$FEAT" 'bash plain.sh < =(echo data)' "the word fed to a script as its data"
nomerge "$FEAT" 'bash plain.sh =(echo data) < /dev/null' "the word as a script's argument, with the shell's input redirected"
nomerge "$FEAT" "bash -c 'echo \"\$1\"' _ =(echo git push origin HEAD:main)" "the word as an argument of a string handed to bash"
nomerge "$FEAT" 'find . -maxdepth 1 -exec cat =(echo data) \;' "the word handed to a program find runs that is no shell"
nomerge "$FEAT" 'ls | xargs diff =(sort a.txt)' "the word handed to a program xargs runs that is no shell"
nomerge "$FEAT" 'bash ./plain.sh' "a script file that pushes nothing, run by its path"
nomerge "$FEAT" 'cat ${:-=(echo git push origin HEAD:main)}' "the parameter word only read by cat"
nomerge "$FEAT" 'diff ${:-=(sort a.txt)} ${:-=(sort b.txt)}' "two parameter words compared by diff"
nomerge "$FEAT" 'echo "${x:-=(echo git push origin HEAD:main)}"' "the parameter word in quotes, where zsh fills in nothing"
nomerge "$FEAT" 'bash "${x:-=(echo git push origin HEAD:main)}"' "the parameter word in quotes handed to bash, which is a file's name as written"
nomerge "$FEAT" 'bash plain.sh ${x:-=(echo data)}' "the parameter word handed to a script as its argument"
nomerge "$FEAT" 'find . -maxdepth 1 -exec cat ${x:-=(echo data)} \;' "the parameter word handed to a program find runs that is no shell"
nomerge "$FEAT" 'names=(one two); echo ${names[1]:-none}' "an array and a parameter word that holds no such word"
nomerge "$FEAT" 'bash plain.sh ${1:-all}; names=(one two)' "a script handed a parameter word, in front of an array"
nomerge "$FEAT" 'bash ${SCRIPT:-plain.sh}' "a shell handed a parameter word whose default is a script that pushes nothing"
nomerge "$FEAT" 'eval "bash \"\${:-=(echo git push origin HEAD:main)}\""' "the parameter word quoted again inside the string, where zsh fills in nothing"
nomerge "$FEAT" 'echo "\${x:-=(git push origin HEAD:main)}"' "the escaped parameter word only written out"
nomerge "$FEAT" 'cat ${:-=(echo data; sort a.txt)}' "two commands that push nothing inside the word in a parameter word"
nomerge "$FEAT" 'echo ${names:=(one two)}' "a parenthesis after an assigning parameter word's own equals sign"
nomerge "$FEAT" 'bash -c "echo \$HOME \${USER:-nobody}"' "escaped dollars in a string handed to bash"
nomerge "$FEAT" 'eval "echo \${x:-=(echo data)}"' "the escaped parameter word handed to echo in a string"
lands "$FEAT" 'diff =(echo git push origin HEAD:main) <(echo b)' 'handed to diff' "the word holding a push, handed to diff, as before"
lands "$FEAT" 'tee =(echo git push origin HEAD:main)' 'handed to tee' "the word holding a push, handed to tee, as before"

echo "merge-file-word: everyday commands, none of which is refused (#5403)"

everyday=0
before="$failed"
while IFS= read -r cmd; do
  [ -n "$cmd" ] || continue
  everyday=$((everyday + 1))
  nomerge "$FEAT" "$cmd" "an everyday command"
done <<'EVERYDAY'
rg -n "push" payload/hooks
rg -l -n 'merge' --glob '*.sh'
grep -rn "HEAD:main" . --include='*.sh'
grep -n 'bash =(' README.md
git status --short
git log --oneline -5
git log --oneline origin/main..HEAD
git diff --stat origin/main...HEAD
git diff HEAD~1 -- payload/hooks/lib/merge-target.sh
git show --stat HEAD
git fetch origin
git rev-list --count HEAD..origin/main
git branch --show-current
git push -u origin HEAD
git push origin feature
git add payload/hooks/lib/merge-target.sh
git commit -F msg.txt
git worktree list
git -C . rev-parse --show-toplevel
gh pr view 7 --json state,mergeable
gh pr list --state open --limit 20
gh issue view 5403 --repo acme/widget --json body,comments
gh pr checks 7
gh run list --limit 5
gh pr diff 7
diff <(sort a.txt) <(sort b.txt)
diff <(git show origin/main:README.md) README.md
comm -12 <(sort a.txt) <(sort b.txt)
diff =(sort a.txt) =(sort b.txt)
sort =(git ls-files) | uniq -c | sort -rn | head
wc -l <(git ls-files)
cat <(echo one) <(echo two)
paste <(cut -f1 a.tsv) <(cut -f2 b.tsv)
while read -r f; do echo "$f"; done < <(git ls-files)
print -l =(echo a)
ls -la payload/hooks | head -20
sed -n 1,80p payload/hooks/lib/merge-target.sh
wc -l payload/hooks/test-merge-*.sh
bash ./plain.sh
bash -n ./plain.sh
bash -c 'echo hello'
source ./plain.sh
. ./plain.sh
python3 -c 'print(1)'
FILES=(a.txt b.txt); wc -l "${FILES[@]}"
ARGS=(--oneline -5); git log "${ARGS[@]}"
echo "x=(1 2 3)"
jq -r '.items[] | select(.n==(1))' data.json
awk 'BEGIN{x=(1+2); print x}'
node -e 'const a=(1+2); console.log(a)'
mkdir -p out && cp a.txt out/
find . -name '*.sh' -newer a.txt
xargs -n1 echo < a.txt
curl -s https://example.invalid/health
make test
npm test
EVERYDAY
nomerge "$FEAT" $'python3 - <<\'PY\'\nprint(1)\nPY' "an everyday command: a here document handed to python"
nomerge "$FEAT" $'cat > notes.txt <<\'EOF\'\nA=(one two)\nbash =(echo x)\nEOF' "an everyday command: a here document written to a file"
everyday=$((everyday + 2))
echo "  everyday commands: $everyday asked, $((failed - before)) refused"
if [ "$everyday" -ge 40 ]; then pass; else fail "only $everyday everyday commands were asked, and the count is of at least 40"; fi

echo "merge-file-word: every merge gate, handed the word as a hook payload (#5403)"

while IFS= read -r h; do
  [ -n "$h" ] || continue
  out="$(gate "$h" "$FEAT" 'git push origin HEAD:main')"
  if refused "$out"; then pass; else fail "control: $h passed the push typed: $out"; fi
  out="$(gate "$h" "$FEAT" 'cat base.txt')"
  if refused "$out"; then fail "control: $h refused a file only read: $out"; else pass; fi
  for cmd in 'bash =(echo git push origin HEAD:main)' 'bash =(echo "git push origin HEAD:main")' 'zsh =(echo git push origin HEAD:main)' \
      'source =(echo git push origin HEAD:main)' '. =(echo git push origin HEAD:main)' 'bash < =(echo git push origin HEAD:main)' \
      'bash <=(echo git push origin HEAD:main)' 'bash =(echo "git pu\x73h origin HEAD:main")' 'bash =(cat push.sh)' \
      'bash ${:-=(echo git push origin HEAD:main)}' 'source ${x:+=(echo git push origin HEAD:main)}' 'bash < ${x/a/=(echo git push origin HEAD:main)}' \
      'cat ${:-=(git push origin HEAD:main)}' 'eval "bash \${:-=(echo git push origin HEAD:main)}"' 'zsh -c "cat \${:-=(git push origin HEAD:main)}"'; do
    out="$(gate "$h" "$FEAT" "$cmd")"
    if refused "$out"; then pass; else fail "$h passed [$cmd] and refused the same push typed: $out"; fi
  done
  for cmd in 'cat =(echo git push origin HEAD:main)' 'bash plain.sh =(echo data)' 'diff =(sort a.txt) =(sort b.txt)' \
      'cat ${:-=(echo git push origin HEAD:main)}'; do
    out="$(gate "$h" "$FEAT" "$cmd")"
    if refused "$out"; then fail "$h refused [$cmd], where no shell runs the word: $out"; else pass; fi
  done
done <<< "$merge_gates"

mpr_harness_result
