#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

OPENING_CHECK_ONLY="206 seconds at the opening check of eee259fa3 and 295 alone at load 27 (2026-12-23), against the 10 a guard may add to every push; it scans no tree, and the push gate selects it only for the everyday commands it reads that list the repository's files"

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
UNTRIED='than every reading of them is made for'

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
MANY='cat ${a:-=(a)} ${b:-=(b)} ${c:-=(c)} ${d:-=(d)} ${e:-=(e)} ${f:-=(f)}'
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

FIVE=': ${a:-=(a)} ${b:-=(b)} ${c:-=(c)} ${d:-=(d)} ${e:-=(e)}'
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

echo "merge-file-word: reading the other ways costs a bounded amount of reading, however the line nests (#5403)"

cat > "$WORK/read-again-cost.py" <<'PY'
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("shell_words", sys.argv[1])
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)
READINGS_MORE_AT_MOST, READ_AGAIN_AT_MOST, RECORDS_TIMES_AT_MOST = int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
FIVE = "${a:-=(a)} ${b:-=(b)} ${c:-=(c)} ${d:-=(d)} ${e:-=(e)}"
LINE_JOINED = "${y:-=\\\n(echo ok)}"


class TooMuch(BaseException):
    pass


def quoted(text):
    return "'" + text.replace("'", "'\\''") + "'"


def nested(depth):
    text = ": " + FIVE
    for _ in range(depth - 1):
        text = ": " + FIVE + "; eval " + quoted(text)
    return text


def places(depth, innermost="a", opens="${a%d:-=(: ", closes=")}"):
    return ": " + "".join(opens % nth for nth in range(depth)) + innermost + closes * depth


def eval_strings(count):
    return "; ".join("eval " + quoted(": ${a%d:-=(a)}" % nth) for nth in range(count))


def escaped_a_level(commands):
    text = ": ${a:-=(a)}; " + "echo aaaa; " * commands + "echo ok"
    for level in range(5):
        text = ": \\${b%d:-=(b)}; eval %s" % (level, quoted(text))
    return text


CASES = [
    ("five places", ": " + FIVE + "; echo ok"),
    ("six places", ": " + FIVE + " ${f:-=(f)}; echo ok"),
    ("five places and 270 commands", ": " + FIVE + "; " + "echo aaaa; " * 270 + "echo ok"),
    ("five places, a shell fed by a pipe and 270 commands", ": " + FIVE + "; echo true | bash; " + "echo {a,b}; " * 270 + "echo ok"),
    ("five places and 2,000 commands", ": " + FIVE + "; " + "echo aaaa; " * 2000 + "echo ok"),
    ("five places and 20,000 commands", ": " + FIVE + "; " + "echo aaaa; " * 20000 + "echo ok"),
    ("five places and a 500 KB word", ": " + FIVE + "; echo " + "a" * 500000),
    ("five places, then 20 eval strings of five", ": " + FIVE + "; " + "; ".join("eval " + quoted(": " + FIVE) for _ in range(20))),
    ("five places, then 200 eval strings of five", ": " + FIVE + "; " + "; ".join("eval " + quoted(": " + FIVE) for _ in range(200))),
    ("five places, then 20 heredocs of five fed to zsh", ": " + FIVE + "\n" + "\n".join("zsh <<'EOF'\n: " + FIVE + "\nEOF" for _ in range(20))),
    ("five places with five escaped ones in an eval string", ": " + FIVE + '; eval ": ' + FIVE.replace("$", "\\$") + '"'),
    ("five places and one split by a line join", ": " + FIVE + "; : ${z:-=\\\n(z)}"),
    ("eval 3 deep, five places a level", nested(3)),
    ("eval 4 deep, five places a level", nested(4)),
    ("eval 5 deep, five places a level", nested(5)),
    ("eval 6 deep, five places a level", nested(6)),
    ("eval 3 deep, then 2,000 commands", nested(3) + "; " + "echo aaaa; " * 2000 + "echo ok"),
    ("one place in each of 200 eval strings", "; ".join("eval " + quoted(": ${a:-=(a)} %d" % nth) for nth in range(200))),
    ("600 places nested one inside the next", places(600)),
    ("2,000 places nested one inside the next", places(2000)),
    ("600 places nested, a shell handed each", places(600, opens="bash ${a%d:-=(: ")),
    ("600 assigned places nested", places(600, opens="x%d==(: ", closes=")")),
    ("600 places nested with a merge innermost", places(600, "a; gh pr merge 7 --squash")),
    ("100 eval strings of one place, then a place split by a line join", eval_strings(100) + "; cat " + LINE_JOINED, 222),
    ("a place, an escaped place, one split by a line join and 2,400 commands",
     ": ${a:-=(a)} \\${b:-=(b)} " + LINE_JOINED + "; " + "echo aaaa; " * 2400 + "echo ok", 26),
    ("eval 5 deep, an escaped place a level, 2,000 commands inside", escaped_a_level(2000)),
]
read, stop_at = [0], [None]


def counting(reader):
    def reads(s, *asked, **given):
        read[0] += len(s)
        if stop_at[0] is not None and read[0] > stop_at[0]:
            raise TooMuch()
        return reader(s, *asked, **given)
    return reads


sw.commands = sw._commands_read = counting(sw._commands_read)
sw.crude_commands = counting(sw.crude_commands)
other_ways = getattr(sw, "_read_the_other_ways", None)
over, worst, crude, heavy, heaviest = [], (0, ""), 0, [], (0, "")


def letters(records):
    return sum(len(record[1]) for record in records)


for name, text, *more_records_at_most in CASES:
    read_too_much = len(over)
    for asks in (sw.read, sw.every_command, sw.read_crudely):
        sw._read_the_other_ways = lambda *asked, **given: []
        read[0], stop_at[0] = 0, None
        asks(text)
        one_way = read[0]
        if other_ways is not None:
            sw._read_the_other_ways = other_ways
        else:
            del sw._read_the_other_ways
        allowed = one_way + len(text) + READINGS_MORE_AT_MOST * one_way + READ_AGAIN_AT_MOST
        read[0], stop_at[0] = 0, allowed
        try:
            answer = asks(text)
        except TooMuch:
            over.append("%s by %s" % (name, asks.__name__))
            continue
        crude += asks is sw.read_crudely and bool(answer)
        worst = max(worst, (round(100 * read[0] / allowed), name))
    if len(over) > read_too_much:
        continue
    stop_at[0] = None
    sw._read_the_other_ways = lambda *asked, **given: []
    one_way = sw.every_command(text)
    if other_ways is not None:
        sw._read_the_other_ways = other_ways
    else:
        del sw._read_the_other_ways
    every = sw.every_command(text)
    allowed = RECORDS_TIMES_AT_MOST * (letters(one_way) + len(text))
    if letters(every) > allowed:
        heavy.append("%s holds %d characters in its records, over %d" % (name, letters(every), allowed))
    elif more_records_at_most and len(every) - len(one_way) > more_records_at_most[0]:
        heavy.append("%s gives %d records more than its one reading, over %d" % (name, len(every) - len(one_way), more_records_at_most[0]))
    heaviest = max(heaviest, (round(100 * letters(every) / allowed), name))
held = not over and not heavy and crude >= 10 and not sw.read_crudely(CASES[0][1])
print("%s: %d lines built to be read many ways, each asked 3 ways and read with at most %d times its one reading (the two readings a shell may make, four readings of a text each, and the first once more) and %d characters (the other ways) more than its one reading and one crude cut take; %d read more (%s); the most was %d%% of what is allowed (%s); %d of the lines are said to be read crudely; the records of each hold at most %d times the characters of its one reading's records and the line, and a line that says how many records its other readings may add adds no more; %d hold more (%s); the most was %d%% of what is allowed (%s)"
      % ("the cost is bounded" if held else "NOT HELD", len(CASES), READINGS_MORE_AT_MOST, READ_AGAIN_AT_MOST, len(over), ", ".join(over) or "none", worst[0], worst[1], crude,
         RECORDS_TIMES_AT_MOST, len(heavy), "; ".join(heavy) or "none", heaviest[0], heaviest[1]))
PY
out="$(python3 -B "$WORK/read-again-cost.py" "$HOOK_DIR/lib/shell-words.py" 9 400000 6 2>&1)"
if holds "$out" "the cost is bounded"; then pass; else fail "a line can be built that a gate reads many times over: $out"; fi
echo "  $out"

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
      'cat ${:-=(git push origin HEAD:main)}' 'eval "bash \${:-=(echo git push origin HEAD:main)}"' 'zsh -c "cat \${:-=(git push origin HEAD:main)}"' \
      '( : ${x:-=(echo a } ); git push origin HEAD:main # } )' '( : ${x:-<(echo a } ); git push origin HEAD:main # } )' \
      'x==(git push origin HEAD:main)' 'eval "cat \${(f):-=(git push origin HEAD:main)}"' \
      '( : ${x:-<(echo a } ); echo git push origin HEAD:main | bash # }'; do
    out="$(gate "$h" "$FEAT" "$cmd")"
    if refused "$out"; then pass; else fail "$h passed [$cmd] and refused the same push typed: $out"; fi
  done
  for cmd in 'cat =(echo git push origin HEAD:main)' 'bash plain.sh =(echo data)' 'diff =(sort a.txt) =(sort b.txt)' \
      'cat ${:-=(echo git push origin HEAD:main)}' '( : ${x:-<(echo a } ); git status # } )' '( : ${x:-<(echo a } ); git status # }'; do
    out="$(gate "$h" "$FEAT" "$cmd")"
    if refused "$out"; then fail "$h refused [$cmd], where no shell runs the word: $out"; else pass; fi
  done
done <<< "$merge_gates"

mpr_harness_result
