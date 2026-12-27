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
unread 'cat ${:-=(echo git push origin HEAD:main | bash)}' "$INPUT" "a shell fed a push on its input, inside the word"

echo "merge-file-word: a command behind a parameter word is read wherever the substitution in the word ends (#5403)"

lands "$FEAT" '( : ${x:-=(echo a } ); git push origin HEAD:main # } )' 'the default branch' "a push behind a parameter word whose =( holds the closing brace"
lands "$FEAT" '( : ${x:-=(echo a } ) || git push origin HEAD:main # } )' 'the default branch' "the same push behind an or"
lands "$FEAT" $'( : ${x:-=(echo a } )\ngit push origin HEAD:main # } )' 'the default branch' "the same push on the next line"
lands "$FEAT" '( : ${x:-=(echo a } ); bash ./push.sh # } )' 'push.sh' "a script file that pushes, behind the same parameter word"
unread '( : ${x:-=(echo a } ); echo git push origin HEAD:main | bash # } )' "$INPUT" "a shell fed a push on its input, behind the same parameter word"
lands "$FEAT" '( : ${x:-<(echo a } ); git push origin HEAD:main # } )' 'the default branch' "the same push where the word holds <(, which passed before"
lands "$FEAT" '( : ${x:->(echo a } ); git push origin HEAD:main # } )' 'the default branch' "the same push where the word holds >(, which passed before"
lands "$FEAT" '( : ${x:-<(echo a } ) || git push origin HEAD:main # } )' 'the default branch' "the same push behind an or, where the word holds <("
lands "$FEAT" '( : ${x:-<(echo a } ); bash ./push.sh # } )' 'push.sh' "a script file that pushes, where the word holds <("
lands "$FEAT" '( : ${x:-<(echo a } ); cat ${y:-=(git push origin HEAD:main)} # } )' 'the default branch' "a push inside a second word, behind one that holds <("
for cmd in '( : ${x:-=(echo a } ); gh pr merge 7 --squash # } )' '( : ${x:-=(echo a } ); gh api -X PUT repos/o/r/pulls/7/merge # } )' \
    '( : ${x:-<(echo a } ); gh pr merge 7 --squash # } )' '( : ${x:->(echo a } ); gh api -X PUT repos/o/r/pulls/7/merge # } )'; do
  if mt_is_pr_merge "$cmd" "$FEAT" && mt_runs_merge "$cmd" "$FEAT"; then pass; else fail "a merge behind a parameter word is not read as one: $cmd"; fi
done
nomerge "$FEAT" '( : ${x:-=(echo a } ); git status # } )' "the same parameter word with nothing that merges behind it"
nomerge "$FEAT" '( : ${x:-<(echo a } ); git status # } )' "the same with <( and nothing that merges behind it"
nomerge "$FEAT" 'diff ${x:-<(sort a.txt)} b.txt' "an everyday <( in a parameter word"

echo "merge-file-word: the same where the reading that runs the substitution never closes (#5403)"

unread '( : ${x:-<(echo a } ); echo git push origin HEAD:main | bash # }' "$INPUT" "a shell fed a push on its input behind <(, where the reading that runs the <( finds no end"
unread '( : ${x:->(echo a } ); echo git push origin HEAD:main | bash # }' "$INPUT" "the same where the word holds >("
unread "( : \${x:-<(echo a } ); printf 'git push origin HEAD:main' | sh # }" "$INPUT" "the same push written by printf and fed to sh"
for cmd in "( : \${x:->(echo a } ); bash <<< 'git push origin HEAD:main' # }" '( : ${x:-<(echo a } ); cat ./push.sh | bash # }' \
    '( : ${x:-<(echo a } ); bash < ./push.sh # }' '( : ${x:-<(echo a } ); echo gh pr merge 7 --squash | bash # }' \
    $'( : ${x:-<(echo a } ); bash <<EOF # }\ngit push origin HEAD:main\nEOF'; do
  if mt_is_pr_merge "$cmd" "$FEAT" && mt_runs_merge "$cmd" "$FEAT"; then pass; else fail "a shell fed a push or a merge behind a parameter word whose <( finds no end is not read as one: $cmd"; fi
done
lands "$FEAT" '( : ${x:-<(echo a } ); git push origin HEAD:main # }' 'the default branch' "control: the same push typed there, which the crude cut finds"
nomerge "$FEAT" '( : ${x:-<(echo a } ); git status # }' "the same parameter word with nothing that merges behind it"
nomerge "$FEAT" '( : ${x:-<(echo a } ); echo building | cat # }' "the same in front of a pipe into no shell"

echo "merge-file-word: each substitution in a parameter word is read both ways, whatever the others are read as (#5403)"

lands "$FEAT" $'( : ${x:-=(echo a # } ); cat ${y:-=(git push origin HEAD:main)}\n) }' 'the default branch' "a push inside a second word, where the first read as a command leaves the second in a comment"
lands "$FEAT" $'( : ${x:-<(echo a # } ); cat ${y:-=(git push origin HEAD:main)}\n) }' 'the default branch' "the same where the first word holds <("
lands "$FEAT" $': ${x:-=(echo a # } ${y:-=(git push origin HEAD:main)}\n) }' 'the default branch' "the same with both words handed to one command"
unread $'( : ${x:-<(echo a } ); { echo git push origin HEAD:main; } | bash\n)' "$INPUT" "a shell both readings list, fed a push in only one of them"
unread $'( : ${x:-=(echo a } ); { echo git push origin HEAD:main; } | bash\n)' "$INPUT" "the same where the word holds =("
lands "$FEAT" "$MANY "'${g:-=(git push origin HEAD:main)}' 'the default branch' "a push inside the seventh word of a line with more substitutions than are read every way"
lands "$FEAT" "$MANY "'${g:-=(bash ./push.sh)}' 'push.sh' "a script file that pushes, in the same place"
lands "$FEAT" 'cat ${a:-=(a)} ${b:-=(b)} ${c:-=(c)} ${d:-=(d)} ${e:-=(e)} ${f:-=(echo a # } ); cat ${y:-=(git push origin HEAD:main)}'$'\n) }' 'the default branch' "a push left in a comment by the sixth word of such a line"
unread 'bash ${a:-=(a)} ${b:-=(b)} ${c:-=(c)} ${d:-=(d)} ${e:-=(e)} ${f:-=(f)} ${g:-=(echo git push origin HEAD:main)}' "$WORD" "a shell handed the seventh word of such a line"
for cmd in "$MANY "'${g:-=(gh pr merge 7 --squash)}' $'cat ${x:-<(echo a # } ); gh pr merge 7 --squash\n) }'; do
  if mt_is_pr_merge "$cmd" "$FEAT" && mt_runs_merge "$cmd" "$FEAT"; then pass; else fail "a merge one reading of a parameter word finds is not read as one: $cmd"; fi
done
unread "$MANY" "$UNTRIED" "a line with more substitutions than are read every way, and nothing that merges: a gate cannot tell, so it is refused as unread"
unread "$MANY; git status" "$UNTRIED" "the same in front of a command that merges nothing"

echo "merge-file-word: the ways read are counted over the whole line, and what a shell may read is read whatever is left (#5403)"

lands "$FEAT" "$FIVE; eval 'cat \${y:-=(git push origin HEAD:main)}'" 'the default branch' "a push inside a word in a string, behind five words that take every way there is to read"
lands "$FEAT" "$FIVE; eval '$FIVE \${g:-=(git push origin HEAD:main)}'" 'the default branch' "the same in the sixth word of the string"
unread "$FIVE; eval '( : \${x:-<(echo a } ); echo git push origin HEAD:main | bash # } )'" "$INPUT" "a shell fed a push behind a word that holds <(, in a string, behind the same five words"
unread "$MANY; ( : \${x:-<(echo a } ); echo git push origin HEAD:main | bash # } )" "$INPUT" "the same on a line with more ways than are read"
unread "$MANY; ( : \${x:-<(echo a } ); echo git push origin HEAD:main | bash # }" "$INPUT" "the same where the reading that runs the <( finds no end"
unread "$FIVE; eval 'bash \${y:-=(echo git push origin HEAD:main)}'" "$WORD" "a shell handed the word in a string, behind the same five words"
for cmd in "$FIVE; eval '$FIVE; eval '\\''cat \${y:-=(gh pr merge 7 --squash)}'\\'''" "$MANY; ( : \${x:-<(echo a } ); gh pr merge 7 --squash # } )" \
    "$FIVE; x==(gh pr merge 7 --squash)"; do
  if mt_is_pr_merge "$cmd" "$FEAT" && mt_runs_merge "$cmd" "$FEAT"; then pass; else fail "a merge behind words that take every way there is to read is not read as one: $cmd"; fi
done
nomerge "$FEAT" "$FIVE; eval 'cat \${y:-=(echo building)}'" "five words and a string whose word runs nothing that merges"
nomerge "$FEAT" "$FIVE; eval 'git status'" "five words and a string that merges nothing"
unread "$MANY; ( : \${x:-<(echo a } ); git status # } )" "$UNTRIED" "more ways than are read, and nothing that merges: a gate cannot tell, so it is refused as unread"

echo "merge-file-word: a command too long for the other ways still gets the two readings a shell may make (#5403)"

LONG="echo $(printf 'a%.0s' {1..1100})"
LONG="${LONG//a/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}"
lands "$FEAT" "$LONG; ( : \${x:-<(echo a } ); git push origin HEAD:main # } )" 'the default branch' "a push behind a word that holds <(, in a command of ${#LONG} characters"
lands "$FEAT" "$LONG; cat \${y:-=(git push origin HEAD:main)}" 'the default branch' "a push inside the word, in a command as long"
unread "$LONG; eval '( : \${x:-<(echo a } ); echo git push origin HEAD:main | bash # } )'" "$INPUT" "a shell fed a push behind the word in a string, in a command as long"
unread "$LONG; ( : \${x:-<(echo a } ); echo git push origin HEAD:main | bash # } )" "$INPUT" "a shell fed a push behind the word, in a command as long"
unread "$LONG; ( : \${x:-<(echo a } ); echo git push origin HEAD:main | bash # }" "$INPUT" "the same where the reading that runs the <( finds no end"
FED="$LONG; ( : \${x:-<(echo a } ); echo gh pr merge 7 --squash | bash # } )"
if mt_is_pr_merge "$FED" "$FEAT" && mt_runs_merge "$FED" "$FEAT"; then pass; else fail "a shell fed a merge behind the word, in a command of ${#LONG} characters, is not read as one"; fi
unread "$LONG; ( : \${x:-<(echo a } ); git status # } )" "$UNTRIED" "a command as long that merges nothing: it is past what the other ways may read, so it is refused as unread"
unread "$LONG; ( : \${x:-<(echo a } ); echo building | cat # } )" "$UNTRIED" "a command as long that feeds no shell"

cat > "$WORK/both-readings.py" <<'PY'
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("shell_words", sys.argv[1])
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)
asked = two_way = ways = listed = past = unsaid = 0
missing = []
for line in open(sys.argv[2], encoding="utf-8"):
    text = line.rstrip("\n").replace("@NL@", "\n").replace("@TAB@", "\t")
    if not text:
        continue
    asked += 1
    plain = sw.quoting_off(text)
    try:
        sw._commands_read(plain, "")
    except sw.Unreadable:
        continue
    records = set(record[1] for record in sw.every_command(text))
    waiting, tried, met_any, first_way, found_this_way = [sw.SUBSTITUTIONS_BASH_READS_IN_A_PARAMETER_WORD, frozenset()], set(), False, [], []
    while waiting and len(tried) < 256:
        way = waiting.pop()
        if way in tried:
            continue
        tried.add(way)
        met = set()
        try:
            cut = sw._commands_read(plain, "", wholes=[], substitutions_read=(way, met))
        except sw.Unreadable:
            cut = []
        met_any = met_any or bool(met)
        if way is not sw.SUBSTITUTIONS_BASH_READS_IN_A_PARAMETER_WORD:
            waiting.extend(way | {at} for at in met if at not in way)
        (first_way if way is sw.SUBSTITUTIONS_BASH_READS_IN_A_PARAMETER_WORD else found_this_way).extend(found for _, found in cut)
    two_way += met_any
    listed += len(first_way)
    missing.extend((text, found) for found in first_way if found not in records)
    if waiting or len(tried) - 2 > sw.WAYS_READ_AT_MOST:
        past += 1
        unsaid += not sw.read_crudely(text)
        continue
    ways += len(tried)
    listed += len(found_this_way)
    missing.extend((text, found) for found in found_this_way if found not in records)
within = sw.read_crudely("cat ${a:-=(a)} ${b:-=(b)}")
held = asked >= 585 and two_way >= 100 and ways > 2 * two_way and past >= 5 and not unsaid and not within and not missing
print("%s: %d commands asked, %d of them holding a substitution the shells end differently, %d of those with more ways to read than the reader takes (%d), each said to be read crudely but for %d; the rest read %d ways in all, %d commands listed by one reading or another, %d of them on no record"
      % ("every command is on a record" if held else "NOT HELD", asked, two_way, past, sw.WAYS_READ_AT_MOST, unsaid, ways, listed, len(missing)))
for text, found in missing[:5]:
    print("  %r is read one way as running %r" % (text, found))
PY
out="$(python3 -B "$WORK/both-readings.py" "$HOOK_DIR/lib/shell-words.py" "$HOOK_DIR/merge-file-word-fixtures/commands.txt" 2>&1)"
if holds "$out" "every command is on a record"; then pass; else fail "a command one reading of a parameter word lists is given to no gate: $out"; fi
echo "  $out"

mpr_harness_result
