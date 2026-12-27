#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

OPENING_CHECK_ONLY="41 seconds alone at load 123 (2026-12-24), against the 10 a guard may add to every push; it scans no tree, and the push gate selects it only for the everyday commands it reads that list the repository's files"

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

echo "merge-file-word: the parameter word behind an escaped dollar, with what zsh allows before its word (#5403)"

unread 'eval "bash \${(f):-=(echo git push origin HEAD:main)}"' "$WORD" "flags in parentheses before the name"
unread 'zsh -c "bash \${(f):-=(echo git push origin HEAD:main)}"' "$WORD" "the same handed to zsh -c"
unread 'eval "source \${(f):-=(echo git push origin HEAD:main)}"' "$WORD" "the same sourced"
unread 'eval "bash \${\${:-}:-=(echo git push origin HEAD:main)}"' "$WORD" "a parameter word as the name"
unread 'eval "x=a; bash \${x/a/=(echo git push origin HEAD:main)}"' "$WORD" "the word as a replacement's new text"
unread 'eval "bash \${\${:-=(echo git push origin HEAD:main)}}"' "$WORD" "the word inside a parameter word that is the name"
lands "$FEAT" 'eval "cat \${(f):-=(git push origin HEAD:main)}"' 'the default branch' "a push inside the word behind flags in parentheses"
lands "$FEAT" 'eval "cat \${(e):-=(git push origin HEAD:main)}"' 'the default branch' "the same behind another flag"
lands "$FEAT" 'eval "cat \${(@):-=(git push origin HEAD:main)}"' 'the default branch' "the same behind the flag that keeps words apart"
lands "$FEAT" 'eval "cat \${x[(r)a]:-=(git push origin HEAD:main)}"' 'the default branch' "the same behind a subscript that holds a flag"
lands "$FEAT" 'eval "cat \${\${:-}:-=(git push origin HEAD:main)}"' 'the default branch' "the same behind a parameter word as the name"
lands "$FEAT" "eval \"x='a b'; cat \\\${x/a b/=(git push origin HEAD:main)}\"" 'the default branch' "the same behind a pattern that holds a blank"
lands "$FEAT" 'cat ${(e):-=(git push origin HEAD:main)}' 'the default branch' "the same typed, asked right after its twin in a string"
for cmd in 'eval ": \${(f):-=(gh pr merge 7 --squash)}"' 'zsh -c ": \${x[(r)a]:-=(gh pr merge 7 --squash)}"'; do
  if mt_is_pr_merge "$cmd" "$FEAT" && mt_runs_merge "$cmd" "$FEAT"; then pass; else fail "a merge inside the word behind an escaped dollar is not read as one: $cmd"; fi
done
nomerge "$FEAT" 'grep -n "\${x:-=(" notes.txt' "an escaped parameter word in a string nothing runs"
nomerge "$FEAT" 'git commit -m "explain \${x:-=(git push origin HEAD:main)}"' "the same in a commit message"

echo "merge-file-word: a line joined by a backslash inside the parameter word (#5403)"

lands "$FEAT" $'cat ${:-\\\n=(git push origin HEAD:main)}' 'the default branch' "a push inside the word, a line join before the ="
lands "$FEAT" $'cat ${:-=\\\n(git push origin HEAD:main)}' 'the default branch' "a line join between the = and the parenthesis"
lands "$FEAT" $'cat $\\\n{:-=(git push origin HEAD:main)}' 'the default branch' "a line join between the dollar and the brace"
lands "$FEAT" $'cat ${:\\\n-=(git push origin HEAD:main)}' 'the default branch' "a line join inside the operator"
lands "$FEAT" $'cat ${x:-${y:-\\\n=(git push origin HEAD:main)}}' 'the default branch' "a line join two parameter words deep"
lands "$FEAT" $'eval "cat \\${:-=\\\n(git push origin HEAD:main)}"' 'the default branch' "a line join behind an escaped dollar in a string"
lands "$FEAT" $'eval "cat \\$\\\n{:-=(git push origin HEAD:main)}"' 'the default branch' "a line join between an escaped dollar and the brace"
unread $'bash ${:-\\\n=(echo git push origin HEAD:main)}' "$WORD" "a shell handed the word, a line join before the ="
unread $'bash ${:-=\\\n(echo git push origin HEAD:main)}' "$WORD" "a shell handed the word, a line join after the ="
unread $'bash $\\\n{:-=(echo git push origin HEAD:main)}' "$WORD" "a shell handed the word, a line join after the dollar"
for cmd in $': ${:-\\\n=(gh pr merge 7 --squash)}' $': ${:-=\\\n(gh pr merge 7 --squash)}'; do
  if mt_is_pr_merge "$cmd" "$FEAT" && mt_runs_merge "$cmd" "$FEAT"; then pass; else fail "a merge inside the word across a line join is not read as one: $cmd"; fi
done

echo "merge-file-word: the word as the value an assignment gives a name, which zsh fills in too (#5403)"

lands "$FEAT" 'x==(git push origin HEAD:main)' 'the default branch' "a push inside the word an assignment is given"
lands "$FEAT" 'x==(git push origin HEAD:main) true' 'the default branch' "the same in front of a command"
lands "$FEAT" 'typeset x==(git push origin HEAD:main)' 'the default branch' "the same behind typeset"
lands "$FEAT" 'export x==(git push origin HEAD:main)' 'the default branch' "the same behind export"
lands "$FEAT" 'x==(bash ./push.sh)' 'push.sh' "a script file that pushes, run inside the word an assignment is given"
lands "$FEAT" $'x=\\\n=(git push origin HEAD:main)' 'the default branch' "the same push with a line join between the two ="
for cmd in 'x==(gh pr merge 7 --squash)' 'export x==(gh api -X PUT repos/o/r/pulls/7/merge)'; do
  if mt_is_pr_merge "$cmd" "$FEAT" && mt_runs_merge "$cmd" "$FEAT"; then pass; else fail "a merge inside the word an assignment is given is not read as one: $cmd"; fi
done
nomerge "$FEAT" 'x==(echo hello)' "an assignment given a word that runs nothing that merges"
nomerge "$FEAT" 'x=(one two); y==(sort a.txt)' "an array beside it"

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
  for front in 'bash ' 'source ' 'bash < '; do
    word="$front"'=('"$inside"')'; twin="$front"'<('"$inside"')'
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


mpr_harness_result
