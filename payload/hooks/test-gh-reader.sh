#!/usr/bin/env bash
# Tests for the one reading of which gh or git subcommand a command runs (claude-config#1188):
# lib/shell-words.py's tool reading, lib/push-scope.sh's ps_runs_gh and ps_runs_git over it, and
# lib/word-position-scan.py, which fails on a hook that reads the subcommand by word position again.
#
# gh takes a subcommand's flags written in front of it (`gh -R o/x pr create`, `gh pr -R o/x create`,
# measured on gh 2.89.0), and every gate but the merge gates read gh by its first three words, so a
# flag in front walked a pull request past the closing keyword and push scope checks. The push gates
# read rtk in front of git and nothing read env or sudo. Each gate's own suite holds it to these
# spellings; this one holds the reading and the scan.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SW="$DIR/lib/shell-words.py"
SCAN="$DIR/lib/word-position-scan.py"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
# A row handed more than its three arguments had a substitution run once for each word bash 3.2
# made of braces in its program, and would compare only the first of those runs.
check_eq(){
  if [ "$#" -ne 3 ]; then bad "$1 (handed $# arguments in place of 3: braces in a substitution were expanded before it ran)"
  elif [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi
}

command -v python3 >/dev/null 2>&1 || { echo "test-gh-reader: python3 is not on PATH, so nothing was verified." >&2; exit 2; }

# The reading of one command, printable: tool|sub|act|word,word,...
reading(){ printf '%s' "$1" | python3 -B "$SW" tool | tr '\035\037' '|,'; }

# --- gh: the subcommand as gh finds it, past flags written in front -------------------------------
check_eq "gh pr create, plain" "gh|pr|create|--fill" "$(reading 'gh pr create --fill')"
check_eq "-R in front of the subcommand" "gh|pr|create|-R,o/x,--fill" "$(reading 'gh -R o/x pr create --fill')"
check_eq "-R between the subcommand and its action" "gh|pr|create|-R,o/x" "$(reading 'gh pr -R o/x create')"
check_eq "--repo=x in front" "gh|pr|edit|--repo=o/x,3" "$(reading 'gh --repo=o/x pr edit 3')"
check_eq "-Rx attached in front" "gh|issue|create|-Ro/x,-t,T" "$(reading 'gh -Ro/x issue create -t T')"
check_eq "a flag in front takes the next word, as gh does, so --fill took pr" "gh|create||--fill,pr" "$(reading 'gh --fill pr create')"
check_eq "--help takes nothing in front" "gh|pr|create|--help" "$(reading 'gh --help pr create')"
check_eq "gh api takes no action" "gh|api||-X,PUT,repos/o/r/pulls/1/merge" "$(reading 'gh -X PUT api repos/o/r/pulls/1/merge')"
check_eq "gh by its path" "gh|pr|merge|7" "$(reading '/opt/homebrew/bin/gh pr merge 7')"
check_eq "a body over several lines stays one word" "gh|pr|create|--body,a"$'\n'"b" "$(reading 'gh pr create --body "a
b"')"

# --- what stands in front of the program ----------------------------------------------------------
check_eq "rtk in front" "gh|pr|create|-R,o/x" "$(reading 'rtk gh -R o/x pr create')"
check_eq "env with a setting and an option in front" "gh|issue|create|" "$(reading 'env -u GH_HOST GH_TOKEN=x gh issue create')"
check_eq "sudo with an option in front" "gh|pr|edit|--repo,o/x,3" "$(reading 'sudo -u dan gh pr --repo o/x edit 3')"
check_eq "an assignment holding a substitution in front" "gh|pr|create|" "$(reading 'GH_TOKEN=$(gh auth token -u a) gh pr create')"
check_eq "a reserved word in front" "gh|pr|create|" "$(reading 'then gh pr create')"
check_eq "exec in front" "gh|issue|create|" "$(reading 'exec gh issue create')"

# --- where the program stands among the command's words (#4873) -----------------------------------
# A gate asking what stands in front of the program (a setting, a runner and its options) is told
# the program's place by the reading. One that looked for the program's name among the words took
# an option's value or a folder of that name for it, and is the hand written reading the scan at
# the end of this suite refuses.
#
# The place is asked for the way the merge gates ask (claude-config#4597): lib/merge-target.sh
# loaded, the line read by ps__read, and each record's place and words taken from PS__R_AT and
# ps__words_at, which is what the one consumer of the place reads (mt__env_repo_front). A call of
# the reader written here can ask for a reading other than the one the gates are answered with,
# and then holds nothing a gate uses. test-merge-target.sh asks that consumer about each line
# given no place.
place(){ # place <command>: for each record, the place of its own name among its words and the word there
  (
    # The library is written for a gate's shell, which does not refuse an unset name.
    set +u
    . "$DIR/lib/merge-target.sh" || { printf 'merge-target.sh did not load'; exit 0; }
    ps__read "$1"; rc=$?
    if [ "$rc" -ne 0 ] && [ "$rc" -ne 3 ]; then printf 'not read: %s' "$rc"; exit 0; fi
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT])); out=""
    while [ "$i" -lt "$end" ]; do
      at="${PS__R_AT[$i]-absent}"; word="-"
      ps__words_at "$i"
      case "$at" in ""|*[!0-9]*) ;; *) [ "$at" -ge "${#PS__W[@]}" ] || word="${PS__W[$at]}" ;; esac
      out="$out${out:+ ; }$at:$word"
      i=$((i + 1))
    done
    printf '%s' "$out"
  ) </dev/null
}
check_eq "#4873 the program's place with nothing in front of it" "0:gh" "$(place 'gh pr merge 7')"
check_eq "#4873 past the settings in front" "2:gh" "$(place 'A=1 GH_REPO=o/x gh pr merge 7')"
check_eq "#4873 past a runner, its options and the settings it gives" "5:gh" "$(place 'GH_REPO=o/x env -u A B=1 gh pr merge 7')"
check_eq "#4873 past two runners" "3:gh" "$(place 'sudo env GH_REPO=o/x gh pr merge 7')"
check_eq "#4873 an option's value that spells the program is not its place" "3:gh" "$(place 'sudo -u gh gh pr merge 7')"
check_eq "#4873 nor is a folder of that name" "4:gh" "$(place 'env -C /tmp/gh GH_REPO=o/x gh pr merge 7')"
check_eq "#4873 nor a setting whose value ends in it" "1:gh" "$(place 'GIT_WORK_TREE=/srv/gh gh pr merge 7')"
check_eq "#4873 a program named by its path" "1:/opt/homebrew/bin/gh" "$(place 'GH_REPO=o/x /opt/homebrew/bin/gh pr merge 7')"
check_eq "#4873 a reserved word in front is no word of the command" "1:gh" "$(place 'then GH_REPO=o/x gh pr merge 7')"
check_eq "#4873 a redirection in front is a word in front" "2:gh" "$(place 'GH_REPO=o/x 2>/dev/null gh pr merge 7')"
check_eq "#4873 a word after the program that spells it moves nothing" "0:gh" "$(place 'gh pr merge 7 --body gh')"
check_eq "#4873 each command of a line has its own place" "0:cd ; 1:gh" "$(place 'cd /tmp && GH_REPO=o/x gh pr merge 7')"
check_eq "#4873 a command that is neither gh nor git has one too" "1:make" "$(place 'CC=clang make all')"
check_eq "#4873 a command a wrapper runs has its own" "0:bash ; 1:gh" "$(place "bash -c 'GH_REPO=o/x gh pr merge 7'")"
# THE FAILURE PATH: where the words from the command's name on are not the last of its words, no
# place is given, so a caller refuses rather than reads a word that may not be the program.
check_eq "#4873 no place for a command of settings alone" ":-" "$(place 'GH_REPO=o/x')"
check_eq "#4873 no place for a name with a ( glued to it, which the reading takes off before it reads the name" ":-" "$(place 'A=1 (gh pr merge 7)')"
check_eq "#4873 nor for one with a { glued to it" ":-" "$(place 'A=1 {gh pr merge 7')"
# A { standing alone behind a setting or a runner is the program to bash and dash, and zsh refuses
# the line, so the word the reading takes for the name behind it is no program a shell runs
# (claude-config#4597).
# The } that closes it starts a command, as in any group, and the command as typed is a record too.
check_eq "#4597 nor for a name behind a { that stands alone behind a setting" ":- ; 0:} ; :-" "$(place 'GH_REPO=o/x { gh pr merge 7 }')"
check_eq "#4597 nor behind one that stands behind a setting and a runner" ":- ; 0:} ; :-" "$(place 'GH_REPO=o/x env { gh pr merge 7 }')"
check_eq "#4597 control: a { that opens a group in front of the setting is no word of the command" "1:gh ; 0:}" "$(place '{ GH_REPO=o/x gh pr merge 7; }')"
check_eq "#4597 control: a { among the program's own words moves nothing" "1:gh" "$(place 'GH_REPO=o/x gh pr merge 7 --body {')"
# The { that opens a function's body stands in front of the settings, as a group's does, so a
# setting typed inside the body is in front of the program there and the place is given.
check_eq "#4597 a setting inside a function's body has its program's place" "3:gh ; 0:} ; 0:f" "$(place 'f() { GH_REPO=o/x gh pr merge 7; }; f')"
check_eq "#4597 so has one in a body written with the word function" "4:gh ; 0:} ; 0:f" "$(place 'function f { GH_REPO=o/x gh pr merge 7 --squash; }; f')"
check_eq "#4597 and one whose header has its parentheses apart" "4:gh ; 0:}" "$(place 'f () { GH_REPO=o/x gh pr merge 7; }')"
check_eq "#4597 control: a { behind a setting inside such a body starts a command, and the command as typed has no place" ":- ; 0:gh ; 0:} ; 0:} ; :-" "$(place 'f() { GH_REPO=o/x { gh pr merge 7 }; }')"

# --- git: the subcommand past the options git takes itself ----------------------------------------
G=git
check_eq "git push, plain" "$G|push||origin,main" "$(reading "$G push origin main")"
check_eq "git -C <dir> push" "$G|push||origin" "$(reading "$G -C /tmp/x push origin")"
check_eq "git -c k=v commit" "$G|commit||-m,x" "$(reading "$G -c user.name=a commit -m x")"
check_eq "env in front of git" "$G|commit||-m,x" "$(reading "env A=1 $G commit -m x")"
check_eq "sudo in front of git" "$G|push||" "$(reading "sudo $G push")"
check_eq "sudo env rtk in front of git" "$G|push||" "$(reading "sudo env A=1 rtk $G push")"
check_eq "an opener glued to git, as the crude cut leaves it" "$G|push||" "$(reading "($G push")"

# --- what is not a run of either -----------------------------------------------------------------
check_eq "a mention inside echo is no command of gh" "" "$(reading 'echo gh pr create')"
check_eq "command -v names gh without running a subcommand" "gh|||" "$(reading 'command -v gh')"
check_eq "another program" "" "$(reading 'ls -la')"

# --- the words a shell reads past to reach the command (claude-config#4526) ----------------------
# bash runs the command behind `builtin command`, and zsh behind each of its precommand modifiers
# (builtin, noglob, nocorrect, -), alone or stacked, with their quotes off. Read as the command's
# name, each hid the command behind it from every gate that asks for a command by its name.
check_eq "#4526 builtin command in front of git" "$G|push||--force,origin,main" "$(reading "builtin command $G push --force origin main")"
check_eq "#4526 noglob in front of git" "$G|push||--force,origin,main" "$(reading "noglob $G push --force origin main")"
check_eq "#4526 nocorrect in front of git" "$G|push||--force" "$(reading "nocorrect $G push --force")"
check_eq "#4526 zsh's - in front of git" "$G|push||--force" "$(reading "- $G push --force")"
check_eq "#4526 command -p in front of git" "$G|push||origin" "$(reading "command -p $G push origin")"
check_eq "#4526 every modifier stacked in front of gh" "gh|pr|merge|7" "$(reading 'nocorrect noglob builtin command gh pr merge 7')"
check_eq "#4526 a quoted modifier, read with its quotes off" "gh|pr|merge|7" "$(reading '"noglob" gh pr merge 7')"
check_eq "#4526 an escaped modifier" "gh|pr|merge|7" "$(reading '\noglob gh pr merge 7')"
check_eq "#4526 a modifier, then a runner with a setting" "$G|commit||-m,x" "$(reading "noglob env A=1 $G commit -m x")"
check_eq "#4526 a setting, then a modifier" "$G|commit||-m,x" "$(reading "A=1 noglob $G commit -m x")"
check_eq "#4526 a reserved word, then a modifier" "gh|pr|create|" "$(reading 'then noglob gh pr create')"
check_eq "#4526 a modifier in front of rtk's own subcommand" "rtk|init||-g" "$(reading 'noglob rtk init -g')"
check_eq "#4526 a redirection between the modifier and the command" "gh|pr|merge|7" "$(reading 'noglob >/dev/null gh pr merge 7')"
check_eq "#4526 a lookup behind builtin names gh without running a subcommand, as command -v does alone" "gh|||" "$(reading 'builtin command -v gh')"
check_eq "#4526 control: a modifier in front of another program runs no gh" "" "$(reading 'noglob ls gh pr create')"
check_eq "#4526 control: a modifier that is an argument is passed over by nothing" "" "$(reading 'echo noglob gh pr create')"
check_eq "#4526 control: a modifier with nothing behind it runs neither" "" "$(reading 'noglob')"
# A cd behind a modifier that leaves it running in the shell itself moves the commands after it;
# zsh runs a cd behind `command` as a program, which moves nothing.
where(){ printf '%s' "$1" | python3 -B "$SW" commands | tr '\037\036' '|;'; }
check_eq "#4526 a cd behind builtin moves the commands after it" "|builtin cd /x ;/x| $G push;" "$(where "builtin cd /x && $G push")"
check_eq "#4526 a cd behind noglob moves the commands after it" "|noglob cd /x ;/x| $G push;" "$(where "noglob cd /x && $G push")"
check_eq "#4526 a cd behind an assignment and a modifier moves them too, as zsh runs it" "|A=1 noglob cd /x ;/x| $G push;" "$(where "A=1 noglob cd /x && $G push")"
check_eq "#4526 and does for a caller that has coproc passed over" "|A=1 noglob cd /x ;/x| $G push;" "$(printf '%s' "A=1 noglob cd /x && $G push" | python3 -B "$SW" --coproc=past commands | tr '\037\036' '|;')"
check_eq "#4526 control: a cd behind command moves none, as before" "|command cd /x ;| $G push;" "$(where "command cd /x && $G push")"
check_eq "#4526 control: a modifier in front of another program moves none" "|noglob ls /x ;| $G push;" "$(where "noglob ls /x && $G push")"
# A caller that judges these words itself asks for them as the command's name, in its own call.
named(){ printf '%s' "$1" | python3 -B "$SW" --modifiers=name tool | tr '\035\037' '|,'; }
check_eq "#4526 asked for as names, noglob is the command's name" "" "$(named "noglob $G push --force")"
check_eq "#4526 asked for as names, builtin is the command's name" "" "$(named 'builtin gh pr merge 7')"
check_eq "#4526 asked for as names, command is still passed over, as it always was" "$G|push||" "$(named "command $G push")"
check_eq "#4526 asked for as names, a cd behind builtin moves none" "|builtin cd /x ;| $G push;" "$(printf '%s' "builtin cd /x && $G push" | python3 -B "$SW" --modifiers=name commands | tr '\037\036' '|;')"
printf 'ls' | python3 -B "$SW" --modifiers=name tool >/dev/null; check_eq "#4526 the asking is taken off the arguments, so the mode still answers with exit 0" "0" "$?"
# A caller that says coproc is passed over has the modifiers passed over whatever else it asks.
check_eq "#4526 coproc said to be passed over still passes a modifier over" "gh|pr|merge|7" "$(printf 'coproc noglob gh pr merge 7' | python3 -B "$SW" --coproc=past tool | tr '\035\037' '|,')"
check_eq "#4526 and does with both askings given" "gh|pr|merge|7" "$(printf 'coproc noglob gh pr merge 7' | python3 -B "$SW" --coproc=past --modifiers=name tool | tr '\035\037' '|,')"

# --- zsh's forms that run the command behind them (claude-config#4597) ----------------------------
# zsh starts the command behind coproc beside the shell, runs the one behind `repeat` and its
# count, and runs the one behind the head of a short loop or a short test. Read as the command's
# name, coproc, repeat, for and if each hid the command behind it from every gate but the merge
# gates. The count is not read, so a command behind `repeat 0` is judged as one that runs.
check_eq "#4597 coproc in front of git" "$G|push||--force,origin,main" "$(reading "coproc $G push --force origin main")"
check_eq "#4597 a group behind coproc" "$G|push||--force,}" "$(reading "coproc { $G push --force }")"
check_eq "#4597 a named coprocess, whose name is no word of the command" "$G|push||--force;,}" "$(reading "coproc P { $G push --force; }")"
check_eq "#4597 repeat and its count in front of git" "$G|push||--force,origin,main" "$(reading "repeat 1 $G push --force origin main")"
check_eq "#4597 repeat 0 in front of git, whose count is not read" "$G|push||--force" "$(reading "repeat 0 $G push --force")"
check_eq "#4597 a count the shell works out" "$G|push||--force" "$(reading "repeat \$n $G push --force")"
check_eq "#4597 a count written as an arithmetic, blanks and all" "$G|push||--force" "$(reading "repeat \$(( 1 + 1 )) $G push --force")"
check_eq "#4597 repeat stacked on repeat" "gh|pr|merge|7" "$(reading 'repeat 1 repeat 2 gh pr merge 7')"
check_eq "#4597 repeat, then a modifier" "$G|push||--force" "$(reading "repeat 1 noglob $G push --force")"
check_eq "#4597 a quoted repeat, read with its quotes off" "gh|pr|merge|7" "$(reading '"repeat" 1 gh pr merge 7')"
check_eq "#4597 the head of a short for" "$G|push||--force" "$(reading "for x (1) $G push --force")"
check_eq "#4597 the head of a short for written with arithmetic" "gh|pr|merge|7" "$(reading 'for ((i=0;i<1;i++)) gh pr merge 7')"
check_eq "#4597 a short test in front of the command it guards" "gh|pr|merge|7" "$(reading 'if [[ -n x ]] gh pr merge 7')"
check_eq "#4597 an arithmetic test in front of the command it guards" "gh|pr|merge|7" "$(reading 'if (( 1 )) gh pr merge 7')"
check_eq "#4597 coproc, then a runner with a setting" "$G|commit||-m,x" "$(reading "coproc env A=1 $G commit -m x")"
check_eq "#4597 a setting, then repeat" "$G|commit||-m,x" "$(reading "A=1 repeat 1 $G commit -m x")"
check_eq "#4597 a reserved word, then repeat" "gh|pr|create|" "$(reading 'then repeat 1 gh pr create')"
check_eq "#4597 coproc in front of rtk's own subcommand" "rtk|init||-g" "$(reading 'coproc rtk init -g')"
check_eq "#4597 control: coproc in front of another program runs no gh" "" "$(reading 'coproc ls gh pr create')"
check_eq "#4597 control: repeat in front of another program runs no gh" "" "$(reading 'repeat 3 echo gh pr create')"
check_eq "#4597 control: a short for in front of another program runs no gh" "" "$(reading 'for x (1) echo gh pr create')"
check_eq "#4597 control: repeat as an argument is passed over by nothing" "" "$(reading 'echo repeat 3 gh pr create')"
check_eq "#4597 control: coproc as an argument is passed over by nothing" "" "$(reading 'echo coproc gh pr create')"
check_eq "#4597 control: repeat and its count with nothing behind them run neither" "" "$(reading 'repeat 3')"
check_eq "#4597 control: coproc with nothing behind it runs neither" "" "$(reading 'coproc')"
# The braces of a group are read as zsh reads them, so the command inside is one of its own.
check_eq "#4597 a group in braces behind repeat is a command of its own" "|repeat 2 ;|{ $G push --force ;|};" "$(where "repeat 2 { $G push --force }")"
check_eq "#4597 a group in braces behind a short for is a command of its own" "|for x (1 2) ;|{ $G push --force ;|};" "$(where "for x (1 2) { $G push --force }")"
# A cd behind repeat or a short loop's head runs in the shell itself and moves the commands after
# it; a cd behind coproc runs in a shell of its own and moves none.
check_eq "#4597 a cd behind repeat moves the commands after it" "|repeat 1 cd /x ;/x| $G push;" "$(where "repeat 1 cd /x && $G push")"
check_eq "#4597 a cd behind coproc moves none" "|coproc cd /x ;| $G push;" "$(where "coproc cd /x && $G push")"
# zsh reads no option of repeat's, so a count that starts with a minus is the count.
check_eq "#4597 a count that starts with a minus is the count" "$G|push||--force,origin,main" "$(reading "repeat -1+2 $G push --force origin main")"
check_eq "#4597 a count that starts with two minuses is the count" "gh|pr|merge|7" "$(reading 'repeat --n gh pr merge 7')"
check_eq "#4597 a cd behind repeat and such a count moves the commands after it" "|repeat -1+2 cd /x ;/x| $G push;" "$(where "repeat -1+2 cd /x && $G push")"
# A brace standing as a word behind a command's name is that command's word to bash, and a { there
# is to zsh as well, so where the reading starts a command at such a brace the command as it was
# typed is a record too, after the others.
texts(){ printf '%s' "$1" | python3 -B "$SW" "${2:-read}" ${2:+read} | python3 -c '
import sys
print("|".join(rec.split("\x1c")[1].strip() for rec in sys.stdin.read().split("\x1e") if rec), end="")'; }
check_eq "#4597 a { behind a command's name in a group: the command as typed is a record too" "{ $G commit -m|{ -x|}|{ $G commit -m { -x" "$(texts "{ $G commit -m { -x; }")"
check_eq "#4597 a } behind a command's name in a group: the command as typed is a record too" "{ $G commit -m|} -x|}|{ $G commit -m } -x" "$(texts "{ $G commit -m } -x; }")"
check_eq "#4597 and so it is in a string a shell is handed" "bash -c '{ $G commit -m } -x; }'|{ $G commit -m|} -x|}|{ $G commit -m } -x" "$(texts "bash -c '{ $G commit -m } -x; }'")"
check_eq "#4597 a group zsh ends in the middle of a line is still cut there" "{ true|} always|{ gh pr merge 7|}|{ true } always { gh pr merge 7 }" "$(texts '{ true } always { gh pr merge 7 }')"
check_eq "#4597 control: a group whose braces stand where a command starts adds no record" "{ echo a|}" "$(texts '{ echo a; }')"
check_eq "#4597 control: a group behind a short test adds no record" "if [[ -n x ]]|{ echo a|}" "$(texts 'if [[ -n x ]] { echo a; }')"
# The command as typed is read for what the line hands it, as the commands it was cut into are.
# A { behind a command's own name is that command's word in bash and in zsh, so a here string or
# heredoc behind it is the shell's own input and the line is read in full. Behind a }, zsh ends
# the group, so what the shell in it is handed is not told by its own words.
read_exit(){ printf '%s' "$1" | python3 -B "$SW" read >/dev/null 2>&1; echo $?; }
check_eq "#4597 a shell with a { among its words is read for the here string behind it" "{ bash -s|{ <<< 'echo hi'|}|{ bash -s { <<< 'echo hi'|echo hi" "$(texts "{ bash -s { <<< 'echo hi'; }")"
check_eq "#4597 and that line is read in full" "0" "$(read_exit "{ bash -s { <<< 'echo hi'; }")"
check_eq "#4597 so is one with a heredoc behind the {" "0" "$(read_exit "$(printf '{ bash -s { <<EOF\necho hi\nEOF\n}')")"
check_eq "#4597 a shell with a } among its words is read for the here string behind it too" "{ bash -s|} <<< 'echo hi'|}|{ bash -s } <<< 'echo hi'|echo hi" "$(texts "{ bash -s } <<< 'echo hi'; }")"
check_eq "#4597 control: behind a }, where zsh ends the group, the line is not read in full" "3" "$(read_exit "{ bash -s } <<< 'echo hi'; }")"
check_eq "#4597 control: a shell in a group with no input of its own is still not read in full" "3" "$(read_exit '{ bash -s { x; }')"
check_eq "#4597 control: nor is a shell in a group zsh opens behind a test" "3" "$(read_exit "if [[ -n x ]] { bash -s <<< 'echo a' } else { bash -s }")"
check_eq "#4597 control: nor one in a group zsh opens behind a loop's own command" "3" "$(read_exit '{ while true { bash -s; break } }')"
check_eq "#4597 a file named behind the { is that shell's input, so a pipe into it is not all it is handed" "3" "$(read_exit "echo 'echo ok' | { bash -s { < /nonexistent/x; }")"
check_eq "#4597 control: a second shell of the group with no input is still not read in full" "3" "$(read_exit "{ bash -s { <<< 'echo a'; bash -s; }")"
check_eq "#4597 control: asked for as names, a brace cuts nothing and adds no record" "{ $G commit -m { -x|}" "$(texts "{ $G commit -m { -x; }" --modifiers=name)"
# A caller that judges these words itself is answered with them as the command's name, by the
# asking it already makes for the modifiers.
check_eq "#4597 asked for as names, coproc is the command's name" "" "$(named "coproc $G push --force")"
check_eq "#4597 asked for as names, repeat is the command's name" "" "$(named "repeat 1 $G push --force")"
check_eq "#4597 asked for as names, a short for's head is the command's name" "" "$(named "for x (1) $G push --force")"
check_eq "#4597 asked for as names, the braces of a group open no command" "|repeat 2 { $G push --force };" "$(printf '%s' "repeat 2 { $G push --force }" | python3 -B "$SW" --modifiers=name commands | tr '\037\036' '|;')"
check_eq "#4597 coproc alone asked for as a name leaves the modifiers passed over" "$G|push||--force" "$(printf '%s' "noglob $G push --force" | python3 -B "$SW" --coproc=name tool | tr '\035\037' '|,')"
check_eq "#4597 and reads coproc as the name" "" "$(printf '%s' "coproc $G push --force" | python3 -B "$SW" --coproc=name tool | tr '\035\037' '|,')"
# A brace behind a setting, outside the test of a loop or an if, starts no command. bash and dash
# read a program named `{gh` there and hand it the setting, and zsh gives a parse error right
# behind typed settings (measured with bash 3.2.57, zsh 5.9 and dash), so
# the setting stays on the record of the command it was typed in front of. Cut at the brace, the
# setting was a command of its own that reached no program, and a gate that judges a command by
# its settings passed the line.
kept(){ # kept <command>: each record as <its settings>><its text>
  printf '%s' "$1" | python3 -B "$SW" read | python3 -c '
import sys
recs = [r.split("\x1c") for r in sys.stdin.read().split("\x1e") if r.strip("\n")]
print(" ; ".join(",".join(f[6].split("\n")) + ">" + f[1].strip() for f in recs), end="")'
}
check_eq "#4597 a setting in front of a { glued to its command stays on that command" "A=1>A=1 {gh pr merge 7" "$(kept 'A=1 {gh pr merge 7')"
check_eq "#4597 so it does where the brace is closed" "A=1>A=1 {gh pr merge 7}" "$(kept 'A=1 {gh pr merge 7}')"
check_eq "#4597 and where the brace stands alone: the } behind it starts a command, and the command as typed is a record too" "A=1>A=1 { gh pr merge 7 ; >} ; >$G push ; A=1>A=1 { gh pr merge 7 }" "$(kept "A=1 { gh pr merge 7 } && $G push")"
check_eq "#4597 and where a ; ends the command inside the braces" "A=1>A=1 { gh pr merge 7 ; >}" "$(kept 'A=1 { gh pr merge 7; }')"
check_eq "#4597 two settings, one with a blank in its value, both stay" "A=x y,B=2>A=\"x y\" B=2 {gh pr merge 7}" "$(kept 'A="x y" B=2 {gh pr merge 7}')"
check_eq "#4597 a setting a runner gives stays" "A=1>env A=1 {gh pr merge 7}" "$(kept 'env A=1 {gh pr merge 7}')"
check_eq "#4597 a setting in front of a runner stays" "A=1>A=1 env {gh pr merge 7}" "$(kept 'A=1 env {gh pr merge 7}')"
check_eq "#4597 a setting in front of a modifier stays" "A=1>A=1 noglob {gh pr merge 7}" "$(kept 'A=1 noglob {gh pr merge 7}')"
check_eq "#4597 a setting in front of repeat and its count stays" "A=1>A=1 repeat 2 {gh pr merge 7}" "$(kept 'A=1 repeat 2 {gh pr merge 7}')"
check_eq "#4597 a setting behind a reserved word stays" "A=1>then A=1 {gh pr merge 7}" "$(kept 'then A=1 {gh pr merge 7}')"
check_eq "#4597 a setting in a group stays, and the group still ends at its own }" "A=1>{ A=1 {gh pr merge 7} ; >}" "$(kept '{ A=1 {gh pr merge 7}; }')"
check_eq "#4597 a setting in front of the braces bash expands into a program and its word stays, in a string bash runs, on the command as typed and on the one the braces make (#5128)" "HUSKY=0>HUSKY=0 {$G,commit} -m x ; HUSKY=0>HUSKY=0 $G commit -m x" "$(kept "bash -c 'HUSKY=0 {$G,commit} -m x'" | sed 's/^[^;]* ; //')"
check_eq "#4597 control: a brace behind repeat and its count still starts a command" ">repeat 2 ; >{gh pr merge 7}" "$(kept 'repeat 2 {gh pr merge 7}')"
check_eq "#4597 control: so does one behind a short test" ">if [[ -n x ]] ; >{gh pr merge 7}" "$(kept 'if [[ -n x ]] {gh pr merge 7}')"
check_eq "#4597 control: and one behind a runner that gives no setting" ">env ; >{gh pr merge 7}" "$(kept 'env {gh pr merge 7}')"
check_eq "#4597 control: a setting that ends at a ; is a command of its own, as it was" "A=1>A=1 ; >{gh pr merge 7}" "$(kept 'A=1; {gh pr merge 7}')"
check_eq "#4597 control: asked for as names, the setting was always on that record" "A=1>A=1 {gh pr merge 7}" "$(printf '%s' 'A=1 {gh pr merge 7}' | python3 -B "$SW" --modifiers=name read | python3 -c '
import sys
f = sys.stdin.read().split("\x1e")[0].split("\x1c")
print(f[6] + ">" + f[1].strip(), end="")')"

# --- a brace behind a setting where zsh opens a body, and the braces after one (claude-config#4597)
# Behind a setting that is, or ends, the test of a while, an until or an if, zsh opens the body at
# the brace and runs the commands in it (measured with zsh 5.9: each of these lines ran its
# merge). Which command of a line is such a test is not followed, so wherever one of those words
# stands before the brace it starts a command as zsh has it, and the command as typed is a record
# too, which keeps the setting on the program bash names for the brace.
tools(){ # tools <command>: what each record that runs gh or git runs, as the tool mode writes it
  printf '%s' "$1" | python3 -B "$SW" read | python3 -c '
import sys
recs = [r.split("\x1c") for r in sys.stdin.read().split("\x1e") if r.strip("\n")]
print(" ; ".join(f[7].replace("\x1d", "|").replace("\x1f", ",") for f in recs if len(f) > 7 and f[7]), end="")'
}
while IFS= read -r line; do
  check_eq "#4597 the merge in a body zsh opens behind a setting is a command of its own: $line" "gh|pr|merge|7" "$(tools "$line")"
done <<'BODIES'
while A=1 { { true } always { gh pr merge 7 } ; break }
while A=1 { if [[ -n "" ]] { true } else { gh pr merge 7 } ; break }
if A=1 { { true } always { gh pr merge 7 } } else { true }
if A=$(false) { true } else { gh pr merge 7 }
until A=$(false) { { true } always { gh pr merge 7 } ; break }
while true; A=1 { { true } always { gh pr merge 7 } ; break }
while true && A=1 { { true } always { gh pr merge 7 } ; break }
if true; A=$(false) { true } else { gh pr merge 7 }
BODIES
check_eq "#4597 so is a force push in such a body" "$G|push||--force,origin,main" "$(tools "while A=1 { { true } always { $G push --force origin main } ; break }")"
check_eq "#4597 the command as typed is a record there too, the setting on it" "A=1>while A=1 ; >{ gh pr merge 7 ; >break ; >} ; A=1>while A=1 { gh pr merge 7 ; >break }" "$(kept 'while A=1 { gh pr merge 7; break }')"
line="while HUSKY=0 {$G,commit} -m x; do break; done"
check_eq "#4597 so a setting in front of the braces bash expands in a loop's test stays on the command as typed, and on the one the braces make (#5128)" "HUSKY=0>while HUSKY=0 ; >{$G,commit} -m x ; HUSKY=0>while HUSKY=0 $G commit -m x ; >do break ; >done ; HUSKY=0>while HUSKY=0 {$G,commit} -m x" "$(kept "$line")"
# Behind a brace that stands behind a setting, a later brace standing as a word starts a command,
# as inside any group: no shell runs such a line, and the gates go on seeing every command of it.
while IFS= read -r line; do
  check_eq "#4597 a merge behind a later brace of a command with a brace behind its setting is a command of its own: $line" "gh|pr|merge|7" "$(tools "$line")"
done <<'LATER'
GH_REPO=acme/widget { true } always { gh pr merge 7 }
A=1 { true } always { gh pr merge 7 }
A=1 { true } { gh pr merge 7 }
GH_REPO=acme/widget {} { gh pr merge 7 }
LATER
# So does a ( right behind such a brace, which opens a subshell as it does at the start of any
# group.
while IFS= read -r line; do
  check_eq "#4597 a merge in a ( right behind a brace that stands behind a setting is a command of its own: $line" "gh|pr|merge|7" "$(tools "$line")"
done <<'PARENS'
GH_REPO=acme/widget { ( gh pr merge 7 ) }
A=1 noglob { ( gh pr merge 7 ) }
{ GH_REPO=acme/widget { ! ( gh pr merge 7 ) }; }
PARENS
check_eq "#4597 so is one glued to the brace, where the command as typed names the merge too" "gh|pr|merge|7 ; gh|pr|merge|7)}" "$(tools 'env A=1 {(gh pr merge 7)}')"
check_eq "#4597 and the settings stay on the command as typed" "GH_REPO=acme/widget>GH_REPO=acme/widget { ; >gh pr merge 7 ; >} ; GH_REPO=acme/widget>GH_REPO=acme/widget { ( gh pr merge 7 ) }" "$(kept 'GH_REPO=acme/widget { ( gh pr merge 7 ) }')"
check_eq "#4597 control: a ( behind a word of such a group opens no subshell" "" "$(tools 'A=1 { echo ( gh pr merge 7 ) }')"
check_eq "#4597 so is one glued inside the later braces, whose closing brace stays on its last word" "gh|pr|merge|7}" "$(tools 'GH_REPO=acme/widget { } {gh pr merge 7}')"
# --- no setting leaves its command, over a table of lines (claude-config#4597) --------------------
# The reading every gate is answered with cuts a line in more places than the reading that takes
# coproc, repeat, the modifiers and the short forms as names, which cuts at no brace. A cut may
# add a command, and must never take a setting off the command it was typed in front of: a gate
# that judges a command by its settings (HUSKY=0, GIT_DIR, GH_REPO) then judges it without them.
# So for every line the parts below make, each setting the names reading gives a record that
# holds the program as typed must be on a record that holds it in the default reading too. Both
# readings are made in one python, the reader loaded twice, so the whole table takes seconds.
# The rows above hold single lines by their exact records; this holds the class.
cat > "$WORK/settings-stay.py" <<'PY'
import importlib.util
import sys

SW = sys.argv[1]


def load(name, **marks):
    spec = importlib.util.spec_from_file_location(name, SW)
    mod = importlib.util.module_from_spec(spec)
    for k, v in marks.items():
        setattr(mod, k, v)
    spec.loader.exec_module(mod)
    return mod


NAMES = load("shell_words_as_names", MODIFIERS_NAME=True)
DEFAULT = load("shell_words_default")

SETTINGS = ("HUSKY=0", "GIT_DIR=/tmp/elsewhere/.git", 'GH_REPO=acme/widget NOTE="a b"')
# What stands in front of the command: the settings, alone and with each word a shell or the
# reader passes over to reach the command's name. @S@ is the settings, @C@ the command.
FRONTS = (
    "@S@ @C@", "env @S@ @C@", "@S@ env @C@", "@S@ env -u X @C@", "env -u X @S@ @C@", "sudo -u dan @S@ @C@",
    "@S@ sudo @C@", "@S@ nice @C@", "@S@ nohup @C@", "@S@ rtk @C@", "@S@ timeout 30 @C@", "@S@ xargs @C@",
    "@S@ exec @C@", "@S@ command @C@", "@S@ builtin @C@", "@S@ noglob @C@", "@S@ nocorrect @C@", "@S@ time @C@",
    "time @S@ @C@", "then @S@ @C@", "! @S@ @C@", "@S@ 2>/dev/null @C@", "@S@ repeat 2 @C@", "@S@ coproc @C@",
    # The settings as the test of a loop or an if, or as the last command of one, where zsh
    # opens a body at a brace behind them.
    "while @S@ @C@", "until @S@ @C@", "if @S@ @C@", "while true; @S@ @C@", "while true && @S@ @C@",
    "if true; @S@ @C@",
)
PROGRAMS = ("gh pr merge 7", "git commit -m x", "git push --force origin main", "psql -f ./wipe.sql",
            "./scripts/release.sh --now")
# How the command is typed: the form, and the word of it that is the program as typed there.
# @P@ is the whole command, @N@ its program, @W@ its first word and @R@ the words after that.
FORMS = (
    ("@P@", "@N@"), ("{@P@}", "{@N@"), ("{@P@", "{@N@"), ("{ @P@ }", "@N@"), ("{ @P@; }", "@N@"),
    ("{@N@,@W@} @R@", "{@N@,@W@}"),
)
# Where the line stands: alone, behind another command, in a string a shell runs, in a group.
PLACES = ("@L@", "true && @L@", "bash -c '@L@'", "{ @L@; }")


def records(mod, line):
    """(text, settings) for each record of the read mode's answer."""
    out = []
    for rec in mod.read(line)[0].split("\x1e"):
        f = rec.split("\x1c")
        if len(f) > 6:
            out.append((f[1], f[6].split("\n") if f[6] else []))
    return out


def left(as_names, as_default, key):
    """(asked, left): each setting the names reading gives a record that holds the word `key`,
    and those of them that no record of the default reading that holds `key` carries."""
    asked, gone = [], []
    for text, settings in as_names:
        if key not in text.split():
            continue
        for s in settings:
            asked.append(s)
            if not any(key in t.split() and s in ss for t, ss in as_default):
                gone.append(s)
    return asked, gone


rows = asked_all = left_all = unasked = 0
for settings in SETTINGS:
    for front in FRONTS:
        for program in PROGRAMS:
            name, word, rest = (program.split(None, 2) + [""])[:3]
            for form, key in FORMS:
                for was, now in (("@P@", program), ("@N@", name), ("@W@", word), ("@R@", rest)):
                    form, key = form.replace(was, now), key.replace(was, now)
                for place in PLACES:
                    line = place.replace("@L@", front.replace("@S@", settings).replace("@C@", form))
                    rows += 1
                    try:
                        asked, gone = left(records(NAMES, line), records(DEFAULT, line), key)
                    except Exception as e:
                        left_all += 1
                        print("RAISED: %s: %r" % (line, e))
                        continue
                    asked_all += len(asked)
                    if not asked:
                        # A row that asks nothing holds nothing, and reads as a row that passed.
                        unasked += 1
                        print("UNASKED: %s: read with these words as names, no record that holds %s has a "
                              "setting" % (line, key))
                    for s in gone:
                        left_all += 1
                        print("LEFT: %s: read with these words as names, %s is on the command that holds %s; "
                              "read as every gate is answered, no record that holds %s carries it" % (line, s, key, key))
# No command leaves the records either. Behind the settings stands a body zsh opens there, or
# braces no shell reads as groups, and the program is typed behind a later brace of it. Every
# gate asks for a command by its name, so the program must be the name of a record of its own:
# read as one command named for the first brace, it is on none.
TESTS = ("while @S@", "until @S@", "if @S@", "while true; @S@", "while true && @S@", "if true; @S@", "@S@")
BODIES = ("{ { true } always { @P@ } ; break }", '{ if [[ -n "" ]] { true } else { @P@ } ; break }',
          "{ true } else { @P@ }", "{ true } always { @P@ }", "{ true } { @P@ }", "{} { @P@ }", "{ } {@P@}",
          "{ @P@; break }")


def named(mod, line, program):
    """True when a record of the line is the program's own: from its name on (field 5), a {
    glued to the name and a } glued to a word taken off, it opens on the program's first two
    words."""
    want = program.split()[:2]
    for rec in mod.read(line)[0].split("\x1e"):
        f = rec.split("\x1c")
        if len(f) > 5 and [w.rstrip("}") for w in f[5].lstrip("{").split()[:2]] == want:
            return True
    return False


body_rows = lost = 0
for settings in SETTINGS:
    for test in TESTS:
        for body in BODIES:
            for program in PROGRAMS:
                for place in PLACES:
                    line = place.replace("@L@", test.replace("@S@", settings) + " " + body.replace("@P@", program))
                    body_rows += 1
                    try:
                        found = named(DEFAULT, line, program)
                    except Exception as e:
                        found = False
                        print("RAISED: %s: %r" % (line, e))
                    if not found:
                        lost += 1
                        print("LOST: %s: no record is named for %s" % (line, " ".join(program.split()[:2])))
# Seen to tell: a brace handed to a command as a word opens nothing, so the words behind it name no record.
body_control = "silent" if named(DEFAULT, "echo { gh pr merge 7 }", "gh pr merge 7") else "told"
# The check is seen to tell: a setting that ends at a ; is on no record of the command behind it,
# so that line's default reading, held against the names reading of the line with no ;, is told.
control = left(records(NAMES, "HUSKY=0 {git commit -m x}"), records(DEFAULT, "HUSKY=0; {git commit -m x}"), "{git")
print("rows=%d asked=%d unasked=%d left=%d control=%s bodies=%d lost=%d named=%s" % (
    rows, asked_all, unasked, left_all, "told" if control == (["HUSKY=0"], ["HUSKY=0"]) else "silent",
    body_rows, lost, body_control))
PY
stay="$(python3 -B "$WORK/settings-stay.py" "$SW" 2>&1)"
# Each row that failed, by name: the first twenty, and how many more there are.
printf '%s\n' "$stay" | awk '/^(LEFT|UNASKED|RAISED|LOST): / && ++shown <= 20'
stay_more="$(printf '%s\n' "$stay" | grep -cE '^(LEFT|UNASKED|RAISED|LOST): ')"
[ "$stay_more" -le 20 ] || echo "... and $((stay_more - 20)) more"
stay_count(){ printf '%s\n' "$stay" | tail -1 | tr ' ' '\n' | grep "^$1=" || echo "$1 was not counted: $(printf '%s\n' "$stay" | tail -1)"; }
check_eq "#4597 over the table, every setting in front of a command read as names is on a record that holds that command" "left=0" "$(stay_count left)"
check_eq "#4597 and every line of the table asked about a setting" "unasked=0" "$(stay_count unasked)"
check_eq "#4597 and the table is the lines its parts make" "rows=10800" "$(stay_count rows)"
check_eq "#4597 control: the check tells of a setting that left its command" "control=told" "$(stay_count control)"
check_eq "#4597 over the bodies, every program typed behind a later brace is the name of a record of its own" "lost=0" "$(stay_count lost)"
check_eq "#4597 and the bodies are the lines their parts make" "bodies=3360" "$(stay_count bodies)"
check_eq "#4597 control: the check tells of a program that is no record's name" "named=told" "$(stay_count named)"
# --- rtk's own subcommand, where rtk runs no other program (claude-config#1468) -------------------
# rtk is read as a runner in front of gh and git (`rtk git push` is git push), so a command whose
# rtk runs a subcommand of its own, `rtk init`, used to read as a command named init. The reading
# says it is rtk's: tool rtk, its subcommand, then the words after it.
check_eq "#1468 rtk init, plain" "rtk|init||-g" "$(reading 'rtk init -g')"
check_eq "#1468 rtk's own option in front of its subcommand" "rtk|init||--show" "$(reading 'rtk -v init --show')"
check_eq "#1468 rtk by its path" "rtk|init||--global,--auto-patch" "$(reading '~/.local/bin/rtk init --global --auto-patch')"
check_eq "#1468 rtk by a path built from a variable, quoted" "rtk|init||" "$(reading '"$HOME/.local/bin/rtk" init')"
check_eq "#1468 command in front of rtk" "rtk|init||" "$(reading 'command rtk init')"
check_eq "#1468 env with a setting in front of rtk" "rtk|init||-g" "$(reading 'env A=1 rtk init -g')"
check_eq "#1468 a reserved word in front of rtk" "rtk|init||" "$(reading 'then rtk init')"
check_eq "#1468 rtk in front of git is still git's" "$G|push||" "$(reading "rtk $G push")"
check_eq "#1468 rtk in front of gh is still gh's" "gh|pr|view|3" "$(reading 'rtk gh pr view 3')"
check_eq "#1468 a mention of rtk init inside echo is no command of rtk" "" "$(reading 'echo "rtk init"')"
check_eq "#1468 nor inside grep's pattern" "" "$(reading 'grep "rtk init" notes.md')"
check_eq "#1468 a bare init is no rtk" "" "$(reading 'init -g')"

printf 'gh pr create' | python3 -B "$SW" tool >/dev/null; check_eq "the tool mode answers with exit 0" "0" "$?"
printf 'ls' | python3 -B "$SW" tool >/dev/null; check_eq "and exit 0 for a command that runs neither, so any other exit is a failed reader" "0" "$?"

# --- the git -C directory comes from the same reading --------------------------------------------
gitdir(){ printf '%s' "$1" | python3 -B "$SW" gitdir; }
check_eq "git -C names its directory" "/tmp/x" "$(gitdir "$G -C /tmp/x push")"
check_eq "and does behind env and sudo" "/tmp/x" "$(gitdir "env A=1 sudo $G -C /tmp/x push")"
check_eq "two -C compose as git composes them" "/tmp/x/y" "$(gitdir "$G -C /tmp/x -C y push")"
check_eq "a -c value is not a directory" "" "$(gitdir "$G -c core.x=y push")"

# --- the settings a command gives its program come from the same reading (claude-config#3947) ----
# The payload write gate reads GIT_DIR and GIT_WORK_TREE from the settings written before git.
# Which words those are is asked of command_settings, the reading that finds the program for every
# gate: found in the gate by looking for a word named git, a setting whose folder is itself called
# git was taken for the program.
settings(){ # settings <command>: the settings of the command's words, as a caller's own split gives them
  python3 -B -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("sw", sys.argv[1])
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)
print(",".join(sw.command_settings(sys.argv[2].split())))' "$SW" "$1" 2>&1 | tail -1
}
check_eq "#3947 a setting written before the program is the command's" "GIT_DIR=/a/.git" "$(settings "GIT_DIR=/a/.git $G checkout -- payload")"
check_eq "#3947 a setting whose folder is called git is a setting, never the program" "GIT_WORK_TREE=/srv/repo/git" "$(settings "GIT_WORK_TREE=/srv/repo/git $G checkout -- payload")"
check_eq "#3947 and so it is before a program named by its path" "GIT_WORK_TREE=/srv/repo/git" "$(settings "GIT_WORK_TREE=/srv/repo/git /usr/bin/$G checkout -- payload")"
check_eq "#3947 the settings env gives are the command's, after its own options" "GIT_DIR=/a/git,GIT_WORK_TREE=/b" "$(settings "env -u X GIT_DIR=/a/git GIT_WORK_TREE=/b $G checkout -- payload")"
check_eq "#3947 one written first and one sudo gives, in the order written" "A=1,GIT_WORK_TREE=/b/git" "$(settings "A=1 sudo -u dan GIT_WORK_TREE=/b/git $G restore payload")"
check_eq "#3947 past a reserved word and a redirection" "GIT_DIR=/a" "$(settings "then GIT_DIR=/a 2>/dev/null rtk $G checkout -- p")"
check_eq "#3947 an opener glued to the first setting is the crude cut's" "GIT_DIR=/a" "$(settings "(GIT_DIR=/a $G checkout -- p")"
check_eq "#3947 a value only the shell knows is kept as it was written" 'GIT_WORK_TREE=$D/git' "$(settings "GIT_WORK_TREE=\$D/git $G checkout -- p")"
check_eq "#3947 a value a caller's split left in its quotes keeps them" 'GIT_WORK_TREE="$D"' "$(settings "GIT_WORK_TREE=\"\$D\" $G checkout -- p")"
check_eq "#3947 control: a runner's option value that looks like a setting is none" "" "$(settings "sudo -p GIT_DIR=/x $G checkout -- p")"
check_eq "#3947 control: a word after the program that looks like a setting is none" "" "$(settings "$G checkout -- GIT_DIR=/x")"
check_eq "#3947 control: a command with no setting has none" "" "$(settings "$G -C /tmp/x checkout -- p")"
check_eq "#3947 control: no words, no settings" "" "$(settings "")"

# --- ps_runs_gh and ps_runs_git, the bash entry -------------------------------------------------
asks(){ # asks <predicate words...> -- <command> : prints yes or no
  local cmd="${*: -1}"; local -a q=("${@:1:$#-2}")
  bash -c '. "$1/lib/push-scope.sh"; shift; c="$1"; shift; if "$@" "$c"; then echo yes; else echo no; fi' _ "$DIR" "$cmd" "${q[@]}"
}
runs(){ bash -c ". \"$DIR/lib/push-scope.sh\"; if ps_runs_gh \"\$1\" \"\$2\" \"\$3\"; then printf 'yes:%s' \"\${PS_RUN_ARGS[*]-}\"; else echo no; fi" _ "$@"; }
check_eq "ps_runs_gh sees pr create behind -R in front" "yes:-R o/x --fill" "$(runs 'gh -R o/x pr create --fill' pr create)"
check_eq "ps_runs_gh sees pr edit behind env and a flag between" "yes:-R o/x 3" "$(runs 'env A=1 gh pr -R o/x edit 3' pr edit)"
check_eq "ps_runs_gh does not take pr view for pr create" "no" "$(runs 'gh -R o/x pr view 3' pr create)"
check_eq "ps_is_gh_pr_create sees a flag in front" "yes" "$(asks ps_is_gh_pr_create -- 'gh -R o/x pr create --fill')"
check_eq "ps_is_gh_pr_create sees one between pr and create" "yes" "$(asks ps_is_gh_pr_create -- 'gh pr --repo o/x create --fill')"
check_eq "ps_is_gh_pr_create sees one behind sudo" "yes" "$(asks ps_is_gh_pr_create -- 'sudo gh --repo=o/x pr create')"
check_eq "ps_is_gh_pr_create does not see one quoted in echo" "no" "$(asks ps_is_gh_pr_create -- 'echo "gh -R o/x pr create"')"
check_eq "ps_is_git_commit sees a commit behind env" "yes" "$(asks ps_is_git_commit -- "env A=1 $G commit -m x")"
check_eq "ps_is_git_commit sees a commit behind sudo" "yes" "$(asks ps_is_git_commit -- "sudo $G commit -m x")"
check_eq "ps_is_git_push sees a push behind env with an option" "yes" "$(asks ps_is_git_push -- "env -u X A=1 $G -C /tmp push")"
check_eq "ps_is_git_push sees a push behind sudo" "yes" "$(asks ps_is_git_push -- "sudo $G push origin main")"
check_eq "ps_is_git_push does not take a commit for a push" "no" "$(asks ps_is_git_push -- "env A=1 $G commit -m push")"

# A reader that crashes must not read as "runs no gh": the crude reading answers instead (L42).
BROKEN="$WORK/broken-sw.py"; printf 'import sys\nsys.exit(3)\n' > "$BROKEN"
crashed="$(bash -c '. "$1/lib/push-scope.sh"; PS_SHELL_WORDS="$2"; if ps_runs_gh "gh -R o/x pr create" pr create; then echo yes; else echo no; fi' _ "$DIR" "$BROKEN")"
check_eq "a crashed reader still lets a pr create be seen" "yes" "$crashed"
crashed="$(bash -c '. "$1/lib/push-scope.sh"; PS_SHELL_WORDS="$2"; if ps_runs_gh "gh run view 3" pr create; then echo yes; else echo no; fi' _ "$DIR" "$BROKEN")"
check_eq "control: the crude reading does not take another group's command for a pr create" "no" "$crashed"
# With no reader there is no list of gh's aliases, so for the pr and issue groups the crude reading
# acts on the group word alone (claude-config#2424): gh pr new is gh pr create, and any other action
# of the group is read as the one asked about too, the reading that sees more, never fewer.
crashed="$(bash -c '. "$1/lib/push-scope.sh"; PS_SHELL_WORDS="$2"; if ps_runs_gh "gh pr new --fill" pr create; then echo yes; else echo no; fi' _ "$DIR" "$BROKEN")"
check_eq "#2424 a crashed reader still lets gh pr new be seen as a pr create" "yes" "$crashed"
crashed="$(bash -c '. "$1/lib/push-scope.sh"; PS_SHELL_WORDS="$2"; if ps_runs_gh "gh -R o/x issue new --title T" issue create; then echo yes; else echo no; fi' _ "$DIR" "$BROKEN")"
check_eq "#2424 and gh issue new as an issue create" "yes" "$crashed"
crashed="$(bash -c '. "$1/lib/push-scope.sh"; PS_SHELL_WORDS="$2"; if ps_runs_gh "gh pr view 3" pr create; then echo yes; else echo no; fi' _ "$DIR" "$BROKEN")"
check_eq "#2424 any action of the pr group counts with no reader, so a pr view is asked about as a create" "yes" "$crashed"
crashed="$(bash -c '. "$1/lib/push-scope.sh"; PS_SHELL_WORDS="$2"; if ps_is_gh_pr_create "gh pr new --fill"; then echo yes; else echo no; fi' _ "$DIR" "$BROKEN")"
check_eq "#2424 ps_is_gh_pr_create with a crashed reader sees gh pr new" "yes" "$crashed"
crashed="$(bash -c '. "$1/lib/push-scope.sh"; PS_SHELL_WORDS="$2"; if ps_runs_git "$3 push origin main" push; then echo "yes:${PS_RUN_ARGS[*]-}"; else echo no; fi' _ "$DIR" "$BROKEN" "$G")"
check_eq "and the crude reading keeps a push's own words, its remote and branch" "yes:origin main" "$crashed"
crashed="$(bash -c '. "$1/lib/push-scope.sh"; PS_SHELL_WORDS="$2"; if ps_runs_gh "gh pr -R o/x create --fill" pr create; then echo "yes:${PS_RUN_ARGS[*]-}"; else echo no; fi' _ "$DIR" "$BROKEN")"
check_eq "and a creation's words after its action" "yes:--fill" "$crashed"

# --- commands run by a wrapper (claude-config#1478) ---------------------------------------------
# Every gate read only commands in command position, so a command another program runs was invisible
# to all of them: `bash -c 'git push --force'`, `eval`, `xargs git push`, `nohup`, `rtk proxy`.
# A launcher that runs its own arguments is read through like env and sudo, by the tool reading.
check_eq "#1478 xargs runs its command" "$G|push||" "$(reading "xargs $G push")"
check_eq "#1478 xargs's own options and their values are passed over" "$G|add||{}" "$(reading "xargs -0 -n 1 -I {} -P 4 $G add {}")"
check_eq "#1478 xargs -I with its value attached" "$G|add||{}" "$(reading "xargs -I{} $G add {}")"
check_eq "#1478 nohup runs its command" "$G|push||origin" "$(reading "nohup $G push origin")"
check_eq "#1478 time with -p in front" "$G|push||" "$(reading "time -p $G push")"
check_eq "#1478 time by its path, with -o and its value" "$G|push||" "$(reading "/usr/bin/time -o out.txt $G push")"
check_eq "#1478 nice with -n and its value" "$G|push||" "$(reading "nice -n 5 $G push")"
check_eq "#1478 nice with an old style number" "$G|push||" "$(reading "nice -10 $G push")"
check_eq "#1478 timeout takes a duration before the command" "$G|push||--force" "$(reading "timeout 30 $G push --force")"
check_eq "#1478 timeout with -s and its value before the duration" "$G|push||" "$(reading "timeout -s KILL 30s $G push")"
check_eq "#1478 caffeinate runs its command" "$G|push||" "$(reading "caffeinate -i -t 600 $G push")"
check_eq "#1478 rtk proxy runs its command" "$G|push||--force" "$(reading "rtk proxy $G push --force")"
check_eq "#1478 rtk proxy with its own option" "gh|issue|create|" "$(reading 'rtk proxy -v gh issue create')"
check_eq "#1478 rtk proxy rtk init is rtk's init" "rtk|init||-g" "$(reading 'rtk proxy rtk init -g')"
check_eq "#1478 rtk proxy init runs a program named init, not rtk's" "" "$(reading 'rtk proxy init -g')"
# The mods' reader (mod-kit hooks/commands.ts, RUNNERS) reads stdbuf and doas too, so this one does.
check_eq "#1478 stdbuf with a value attached" "$G|push||" "$(reading "stdbuf -oL $G push")"
check_eq "#1478 doas with -u and its value" "$G|push||" "$(reading "doas -u root $G push")"
check_eq "#1478 launchers stack" "$G|push||" "$(reading "nohup nice -n 5 timeout 30 sudo env A=1 $G push")"

# A command given to a shell as a string, or to eval, is a command line of its own: read in the one
# reading as records after the wrapper's, recursively, in the directory the wrapper runs in. Each
# record printed as tool|sub|act ("-" for none), then !wrapper when it cannot be read, then @dir.
records(){ printf '%s' "$1" | python3 -B "$SW" read | python3 -c '
import sys
out = []
for rec in sys.stdin.read().split("\x1e"):
    if not rec:
        continue
    f = rec.split("\x1c")
    s = "|".join(f[7].split("\x1d")[:3]) if f[7] else "-"
    if len(f) > 8 and "\x1d" in f[8]:
        s += "!" + f[8].split("\x1d")[0]
    if f[0]:
        s += "@" + f[0]
    out.append(s)
print(" ; ".join(out))'; }
check_eq "#1478 bash -c" "- ; $G|push|" "$(records "bash -c '$G push --force'")"
check_eq "#1478 sh -c" "- ; $G|push|" "$(records "sh -c \"$G push\"")"
check_eq "#1478 zsh -c" "- ; $G|push|" "$(records "zsh -c '$G push'")"
check_eq "#1478 a flag joined to -c" "- ; $G|push|" "$(records "bash -lc '$G push'")"
check_eq "#1478 flags before -c, one taking a value" "- ; $G|push|" "$(records "bash -e -o pipefail -c '$G push'")"
check_eq "#1478 -- between -c and its string" "- ; $G|push|" "$(records "bash -c -- '$G push'")"
check_eq "#1478 a shell by its path" "- ; $G|push|" "$(records "/bin/bash -c '$G push'")"
check_eq "#1478 the shell's own arguments after its string are not commands" "- ; $G|push|" "$(records "sh -c '$G push \"\$1\"' sh origin")"
check_eq "#1478 several commands in the string" "- ; - ; $G|push|" "$(records "bash -c 'echo hi && $G push'")"
check_eq "#1478 a cd inside the string moves the commands after it" "- ; - ; $G|push|@/tmp/x" "$(records "bash -c 'cd /tmp/x && $G push'")"
check_eq "#1478 the string runs where the wrapper does" "- ; -@/tmp/a ; $G|push|@/tmp/a" "$(records "cd /tmp/a && bash -c '$G push'")"
check_eq "#1478 a cd in the string does not move what follows the wrapper" "- ; - ; $G|commit|" "$(records "bash -c 'cd /tmp/x' ; $G commit -m m")"
check_eq "#1478 a shell inside a shell" "- ; - ; $G|push|" "$(records "bash -c \"sh -c '$G push'\"")"
check_eq "#1478 behind a launcher" "- ; $G|push|" "$(records "nohup bash -c '$G push' &")"
check_eq "#1478 xargs running sh -c" "- ; $G|push|" "$(records "xargs -I{} sh -c '$G push {}'")"
check_eq "#1478 eval of plain words" "- ; $G|push|" "$(records "eval $G push --force")"
check_eq "#1478 eval of one quoted string holding two commands" "- ; $G|commit| ; $G|push|" "$(records "eval '$G commit -m x && $G push'")"
check_eq "#1478 env -S splits its string into the command" "- ; $G|push|" "$(records "env -S '$G push --force'")"
check_eq "#1478 a gh command in the string" "- ; gh|issue|create" "$(records "bash -c 'gh issue create --title T'")"
check_eq "#1478 rtk init in the string" "- ; rtk|init|" "$(records "sh -c 'rtk init -g'")"
check_eq "#1478 a variable among the string's arguments is read as it would be bare" "- ; $G|push|" "$(records "bash -c \"$G push origin \$BRANCH\"")"

# The programs that run a command line made of their own arguments: find's -exec and -ok, watch,
# script and GNU parallel, as the mods' reader reads find -exec (mod-kit hooks/commands.ts).
check_eq "#1478 find -exec ... ;" "- ; $G|add|" "$(records "find . -name '*.md' -exec $G add {} \\;")"
check_eq "#1478 find -exec ... + and a second -exec" "- ; $G|add| ; $G|commit|" "$(records "find . -exec $G add {} + -exec $G commit -m x \\;")"
check_eq "#1478 find -ok" "- ; $G|push|" "$(records "find . -maxdepth 0 -ok $G push \\;")"
check_eq "#1478 find -exec running sh -c" "- ; - ; $G|push|" "$(records "find . -maxdepth 0 -exec sh -c '$G push' \\;")"
check_eq "#1478 find -execdir runs in each file's own directory, which cannot be told" "-!find -execdir ; $G|push|" "$(records "find . -execdir $G push \\;")"
check_eq "#1478 find -exec that never ends" "-!find -exec" "$(records "find . -exec $G push")"
check_eq "#1478 watch, its words a command line" "- ; $G|status| ; $G|push|" "$(records "watch -n 5 '$G status && $G push'")"
check_eq "#1478 watch -x runs its words as they stand" "- ; $G|push|" "$(records "watch -x -n 5 $G push")"
check_eq "#1478 script -c, util-linux" "- ; $G|push|" "$(records "script -q -c '$G push' /dev/null")"
check_eq "#1478 script with a file then a command, macOS" "- ; $G|push|" "$(records "script -q /dev/null $G push --force")"
check_eq "#1478 parallel's command before :::" "- ; $G|push|" "$(records "parallel -j 2 $G push ::: origin upstream")"
check_eq "#1478 parallel with no command runs its arguments" "- ; $G|push| ; -" "$(records "parallel ::: '$G push' 'ls'")"
check_eq "#1478 parallel reading its commands from its input" "-!parallel" "$(records "parallel -j 4 < jobs.txt")"
check_eq "#1478 a shell running a script file cannot be read" "-!bash" "$(records 'bash ./deploy.sh --fast')"
check_eq "#1478 nor sh with an option and a script file" "-!sh" "$(records 'sh -e scripts/x.sh')"
check_eq "#1478 control: find with no -exec" "-" "$(records "find . -name '$G'")"
check_eq "#1478 control: watch mentioned by echo" "-" "$(records "echo watch $G push")"

# A wrapped string that cannot be read is said to be unreadable, naming the wrapper, so a gate can
# refuse rather than pass it.
check_eq "#1478 a variable holding the whole command" "-!bash -c ; -" "$(records 'bash -c "$CMD"')"
check_eq "#1478 a substitution holding the whole command" "- ; -!sh -c ; - ; -" "$(records 'sh -c "$(cat cmd.txt)"')"
check_eq "#1478 a variable holding a later command of the string" "-!bash -c ; - ; -" "$(records 'bash -c "set -e; $CMD"')"
check_eq "#1478 eval of a variable" "-!eval ; -" "$(records 'eval "$CMD"')"
check_eq "#1478 eval of a substitution" "- ; -!eval ; - ; -" "$(records 'eval "$(ssh-agent -s)"')"
check_eq "#1478 eval that changes directory for the commands after it" "-!eval ; - ; $G|push|" "$(records "eval 'cd /tmp' && $G push")"
check_eq "#1478 a string holding a quote that never closes" "-!bash -c ; $G|push|" "$(records "bash -c \"$G push 'x\"")"
# A shell fed its commands runs them, so they are read as its commands, the shell keeping the reason
# it is not read by its own words (claude-config#4507).
check_eq "#1478 a shell fed a here string" "-!bash ; $G|push|" "$(records "bash <<< '$G push'")"
check_eq "#1478 a shell fed by a pipe" "- ; -!sh ; $G|push|" "$(records "echo '$G push' | sh")"
check_eq "#1478 a shell fed a heredoc" "-!bash ; $G|push|" "$(records "$(printf 'bash <<EOF\n%s push\nEOF' "$G")")"
check_eq "#1478 wrapped more than five deep" "- ; - ; - ; - ; - ; -!eval" "$(records "eval eval eval eval eval eval $G push")"
check_eq "#1478 five deep is still read" "- ; - ; - ; - ; - ; $G|push|" "$(records "eval eval eval eval eval $G push")"

# What only mentions a wrapper stays text.
check_eq "#1478 control: a wrapper inside echo" "-" "$(records "echo \"bash -c '$G push'\"")"
check_eq "#1478 control: inside a grep pattern" "-" "$(records "grep \"bash -c '$G push'\" notes.md")"
check_eq "#1478 control: inside a commit message" "$G|commit|" "$(records "$G commit -m \"bash -c '$G push'\"")"
check_eq "#1478 control: inside a heredoc body" "-" "$(records "$(printf "cat <<'EOF'\nbash -c '%s push'\neval %s push\nEOF" "$G" "$G")")"
check_eq "#1478 control: eval mentioned by echo" "-" "$(records "echo eval $G push")"
check_eq "#1478 control: a shell asked its version" "-" "$(records 'bash --version')"
check_eq "#1478 control: python's -c is not a shell's" "-" "$(records "python3 -c 'import os; os.system(\"x\")'")"

check_eq "#1478 ps_is_git_push sees a push in bash -c" "yes" "$(asks ps_is_git_push -- "bash -c '$G push --force'")"
check_eq "#1478 and through xargs" "yes" "$(asks ps_is_git_push -- "printf 'a\n' | xargs $G push origin")"
check_eq "#1478 and through eval" "yes" "$(asks ps_is_git_push -- "eval '$G push'")"
check_eq "#1478 control: not one in echo" "no" "$(asks ps_is_git_push -- "echo \"bash -c '$G push'\"")"
check_eq "#1478 ps_is_gh_pr_create sees one in sh -c" "yes" "$(asks ps_is_gh_pr_create -- "sh -c 'gh pr create --fill'")"
check_eq "#1478 ps_is_git_commit sees one through rtk proxy" "yes" "$(asks ps_is_git_commit -- "rtk proxy $G commit -m x")"
unread(){ bash -c ". \"$DIR/lib/push-scope.sh\"; if ps_unreadable \"\$1\"; then printf '%s|%s' \"\$PS_UNREAD_WRAPPER\" \"\$PS_UNREAD_WHY\"; else echo none; fi" _ "$1"; }
u="$(unread 'X=1; bash -c "$CMD"')"
check_eq "#1478 ps_unreadable names the wrapper" "bash -c" "${u%%|*}"
case "$u" in *"variable"*) ok ;; *) bad "#1478 and says why it cannot be read: $u" ;; esac
check_eq "#1478 ps_unreadable: nothing unreadable in a plain wrapper" "none" "$(unread "bash -c '$G push'")"

# --- a brace expansion in a program's name (claude-config#5128) -----------------------------------
# bash expands the braces in a command's own name before it runs anything, so `{gh,pr} merge 7`
# runs gh with pr, merge and 7, and zsh does the same behind a runner or a modifier (measured with
# bash 3.2.57 and zsh 5.9). The command as typed stays a record, and the command bash makes of it
# is a record right after it, settings and runners and all. Where the braces are in a form the
# reading does not model (a sequence, braces inside braces, a quote, a variable, an empty
# alternative, a second pair), the command as typed is a record once more, marked as one that
# cannot be read, and so is one whose expansion changes directory.
check_eq "#5128 the command bash makes of the braces is a record after the one typed" "{gh,pr} merge 7 --squash|gh pr merge 7 --squash" "$(texts '{gh,pr} merge 7 --squash')"
check_eq "#5128 and it is read as that program" "- ; gh|pr|merge" "$(records '{gh,pr} merge 7 --squash')"
c="bash -c '{gh,pr} merge 7 --squash'"
check_eq "#5128 in a string a shell is handed" "- ; - ; gh|pr|merge" "$(records "$c")"
check_eq "#5128 three words in the braces" "- ; gh|pr|merge" "$(records '{gh,pr,merge} 7')"
check_eq "#5128 words in front of and behind the braces are on each word they make" "/opt/x/{gh,pr}.sh 7|/opt/x/gh.sh /opt/x/pr.sh 7" "$(texts '/opt/x/{gh,pr}.sh 7')"
# The words the reader makes of the braces are the ones a real shell makes. Each name is handed
# to bash, and to zsh where the Mac has it, as an argument of echo, where both expand braces as
# they do in a name.
while IFS= read -r w; do
  made="$(texts "$w 7")"; made="${made#*|}"
  for sh in bash zsh; do
    command -v "$sh" >/dev/null 2>&1 || continue
    check_eq "#5128 $sh makes the words of $w that the reader does" "$("$sh" -c "echo $w 7")" "$made"
  done
done <<'NAMES'
{gh,pr}
{gh,pr,merge}
g{h,x}
{g,x}h
a{b,c}d
/opt/x/{gh,pr}.sh
{a-b,c.d}
{a:b,c@d}
{a%b,c+d}
{a_b,/c}
{a..b,c}
NAMES
check_eq "#5128 behind a runner" "- ; - ; gh|pr|merge" "$(records 'command {gh,pr} merge 7')"
c="if true; then {$G,push} --force; fi"
check_eq "#5128 behind a reserved word" "- ; - ; $G|push| ; -" "$(records "$c")"
c="repeat 1 noglob {$G,push} --force"
check_eq "#5128 behind the words zsh reads past" "- ; - ; $G|push|" "$(records "$c")"
check_eq "#5128 a setting in front stays on the command made of the braces" "GH_REPO=o/x>GH_REPO=o/x command {gh,pr} merge 7 ; GH_REPO=o/x>GH_REPO=o/x command gh pr merge 7" "$(kept 'GH_REPO=o/x command {gh,pr} merge 7')"
c="env HUSKY=0 {$G,commit} -m x"
check_eq "#5128 so does one a runner gives" "HUSKY=0>env HUSKY=0 {$G,commit} -m x ; HUSKY=0>env HUSKY=0 $G commit -m x" "$(kept "$c")"
c="HUSKY=0 {$G,commit} -m x"
check_eq "#5128 and one typed right in front of the braces" "HUSKY=0>HUSKY=0 {$G,commit} -m x ; HUSKY=0>HUSKY=0 $G commit -m x" "$(kept "$c")"
c="cd /tmp/a && {$G,push} --force"
check_eq "#5128 the command made of the braces runs where the one typed does" "- ; -@/tmp/a ; $G|push|@/tmp/a" "$(records "$c")"
c="{bash,-c} 'gh pr merge 7'"
check_eq "#5128 a wrapper made of the braces hands its string over" "- ; - ; gh|pr|merge" "$(records "$c")"
c="{bash,-c} '{gh,pr} merge 7'"
check_eq "#5128 and a name in braces inside that string is read too" "- ; - ; - ; gh|pr|merge" "$(records "$c")"
check_eq "#5128 ps_runs_gh sees the merge in the record the braces make" "yes:7 --squash" "$(runs 'gh pr merge 7 --squash' pr merge)"
c="bash -c '{$G,push} --force origin main'"
check_eq "#5128 ps_is_git_push sees the push" "yes" "$(asks ps_is_git_push -- "$c")"
c="command {$G,commit} --no-verify -m x"
check_eq "#5128 ps_is_git_commit sees the commit" "yes" "$(asks ps_is_git_commit -- "$c")"
check_eq "#5128 nothing unreadable in braces that are read" "none" "$(unread '{gh,pr} merge 7')"
# What the reading does not model is a record marked as unreadable, the command as typed.
while IFS= read -r line; do
  u="$(unread "$line")"
  check_eq "#5128 braces the reading does not model are marked: $line" "brace" "${u%%|*}"
  case "$u" in *"braces the shell expands"*) ok ;; *) bad "#5128 and the mark says why: $line: $u" ;; esac
done <<'UNMODELED'
{1..3} pr merge 7
{g..g}{h..h} pr merge 7
{{gh,pr},merge} 7
{$x,pr} merge 7
$x{,} pr merge 7
{"gh",pr} merge 7
{g\h,pr} merge 7
{gh,'pr merge'} 7
{gh,} pr merge 7
{,gh} pr merge 7
{g,g}{h,h} 7
{gi,--work-tree=/tmp/roo}t push --force origin main
{gh,$(echo pr)} merge 7
{gh,`echo pr`} merge 7
{gh,pr}$y merge 7
{gh,~} merge 7
{gh,*} merge 7
/usr/bin/{e..e}nv gh pr merge 7
command {1..3} pr merge 7
GH_REPO=o/x env {gh,pr}{,} merge 7
bash -c '{g..g}{h..h} pr merge 7'
if true; then {a..c} x; fi
{1,2}{ 7
x}{a,b} 7
UNMODELED
check_eq "#5128 the marked record is the command as typed, after the one that was always there" "{1..3} pr merge 7|{1..3} pr merge 7" "$(texts '{1..3} pr merge 7')"
check_eq "#5128 a script run by a path holding such braces keeps its own reason on its own record" "-!direct ; -!brace" "$(records './{a..c}.sh x')"
marks(){ # marks <command>: the wrapper and reason of each record marked as a name in braces, or none
  printf '%s' "$1" | python3 -B "$SW" read | python3 -c '
import sys
m = [f[8].replace("\x1d", "|") for f in (r.split("\x1c") for r in sys.stdin.read().split("\x1e") if r.strip("\n")) if len(f) > 8 and f[8].startswith("brace\x1d")]
print(" ; ".join(m) or "none", end="")'
}
c="{cd,/tmp/a} && $G push"
u="$(marks "$c")"
check_eq "#5128 braces that make a cd are marked, since the commands after it run elsewhere" "brace" "${u%%|*}"
case "$u" in *"changes directory"*) ok ;; *) bad "#5128 and the mark says the directory changes: $u" ;; esac
# Braces bash expands nothing of add no record and mark nothing.
while IFS= read -r line; do
  check_eq "#5128 control: no braces bash expands, so no record is added: $line" "$line" "$(texts "$line")"
  check_eq "#5128 control: and nothing is marked: $line" "none" "$(marks "$line")"
done <<'PLAIN'
'{gh,pr}' merge 7
"{gh,pr}" merge 7
\{gh,pr} merge 7
{gh,pr\} merge 7
{gh\,pr} merge 7
{gh} pr merge 7
{gh,pr merge 7
{gh..pr merge 7
${HOME}/bin/tool --flag
PLAIN
check_eq "#5128 control: a group's braces are no expansion" "{ gh pr merge 7|}" "$(texts '{ gh pr merge 7; }')"
check_eq "#5178 braces among the arguments are written out once those of the name are, in the command the name's braces make" "command|{gh,pr} merge 7 --body {a,b}|command gh pr merge 7 --body {a,b}|command gh pr merge 7 --body a b" "$(texts 'command {gh,pr} merge 7 --body {a,b}')"
# The command the braces make is read again for a name in braces of its own, never for the
# commands of a substitution in it, which the line's own reading expands, so names in braces
# standing N deep inside one another read in at most N squared records, never doubling with each
# level: twelve deep, a doubling gives thousands.
deep='{echo,a}'
for _ in 1 2 3 4 5 6 7 8 9 10 11; do deep="{echo,a} \$($deep)"; done
n="$(printf '%s' "$deep" | python3 -B "$SW" read | tr -cd '\036' | wc -c | tr -d ' ')"
if [ "${n:-0}" -ge 24 ] && [ "$n" -le 144 ]; then ok; else bad "#5128 names in braces twelve deep read in $n records, outside 24 to 144"; fi
# every_command, the reading the gates written in python take, gives the same records.
c='{gh,pr} merge 7'; d='{1..3} x'
check_eq "#5128 every_command gives the command made of the braces, and the mark" "[('', '{gh,pr} merge 7', '', '', 0), ('', 'gh pr merge 7', '', '', 0)] [('{1..3} x', '', False), ('{1..3} x', 'brace', True)]" "$(python3 -B -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("sw", sys.argv[1]); sw = importlib.util.module_from_spec(spec); spec.loader.exec_module(sw)
print(sw.every_command(sys.argv[2]), [(t, w, y == sw.WHY_BRACE) for _d, t, w, y, _n in sw.every_command(sys.argv[3])])' "$SW" "$c" "$d")"
# A runner between the line and the name. The braces can make the runner (`{command,-p}`) with a
# second name in braces behind it; they can stand behind a runner and make its options and the
# program together (`command {-p,gh}`), where the cut splits the runner off as a command of its
# own; and they can be the program find -exec, script or watch runs. Each is read as the command
# bash runs, with the runner in front of it, or marked.
last_text(){ local t; t="$(texts "$1")"; printf '%s' "${t##*|}"; }
last_field(){ local r; r="$(records "$1")"; printf '%s' "${r##* ; }"; }
while IFS= read -r row; do
  line="${row%% => *}"; want="${row##* => }"
  check_eq "#5128 the command bash runs is the last record, its runner in front: $line" "$want" "$(last_text "$line")"
  check_eq "#5128 and it is read as the merge: $line" "gh|pr|merge" "$(last_field "$line")"
done <<'RUNNERS'
{command,-p} {gh,pr} merge 7 => command -p gh pr merge 7
GH_REPO=o/x {command,-p} {gh,pr} merge 7 => GH_REPO=o/x command -p gh pr merge 7
nice {command,-p} {gh,pr} merge 7 => nice command -p gh pr merge 7
{sudo,-n} {command,-p} {gh,pr} merge 7 => sudo -n command -p gh pr merge 7
command {-p,gh} pr merge 7 => command -p gh pr merge 7
env {-i,gh} pr merge 7 => env -i gh pr merge 7
sudo {-n,gh} pr merge 7 => sudo -n gh pr merge 7
time command {-p,gh} pr merge 7 => time command -p gh pr merge 7
echo 7 | xargs {-n,1,gh} pr merge => xargs -n 1 gh pr merge
bash -c 'command {-p,gh} pr merge 7' => command -p gh pr merge 7
find . -maxdepth 0 -exec {gh,pr} merge 7 \; => gh pr merge 7
find . -maxdepth 0 -exec env {-i,gh} pr merge 7 \; => env -i gh pr merge 7
script -q /dev/null {gh,pr} merge 7 => gh pr merge 7
RUNNERS
check_eq "#5128 a runner in front stays on the command made of the braces" "command gh pr merge 7" "$(last_text 'command {gh,pr} merge 7')"
check_eq "#5128 a setting in front of a runner the braces make stays on the command they make" "GH_REPO=o/x>GH_REPO=o/x command -p gh pr merge 7" "$(k="$(kept 'GH_REPO=o/x {command,-p} {gh,pr} merge 7')"; printf '%s' "${k##* ; }")"
c="{command,-p} {$G,push} --force origin main"
check_eq "#5128 ps_is_git_push sees the push behind a runner the braces make" "yes" "$(asks ps_is_git_push -- "$c")"
c="nice {-n,5,$G} push --force origin main"
check_eq "#5128 ps_is_git_push sees the push where the braces make a runner's options and the program" "yes" "$(asks ps_is_git_push -- "$c")"
c="find . -maxdepth 0 -exec {$G,push} --force origin main \\;"
check_eq "#5128 ps_is_git_push sees the push find -exec runs behind a name in braces" "yes" "$(asks ps_is_git_push -- "$c")"
c="cd /tmp/a && command {-p,$G} push --force"
check_eq "#5128 the command made behind a runner runs where the one typed does" "- ; -@/tmp/a ; -@/tmp/a ; $G|push|@/tmp/a" "$(records "$c")"
# Behind find -exec and script the words reach the reader already split. Once the name among
# them is in braces, what it makes can be a runner, so the program is a later word in braces.
while IFS= read -r row; do
  line="${row%% => *}"; want="${row##* => }"
  check_eq "#5128 a second word in braces among the words find -exec or script runs is read: $line" "$want" "$(last_text "$line")"
  check_eq "#5128 and the command is read as the merge: $line" "gh|pr|merge" "$(last_field "$line")"
done <<'LATER'
find . -maxdepth 0 -exec {command,-p} {gh,pr} merge 7 \; => command -p gh pr merge 7
find . -maxdepth 0 -exec {env,-i} {gh,pr} merge 7 \; => env -i gh pr merge 7
find . -maxdepth 0 -exec {nohup,nice} {nohup,nice} gh pr merge 7 \; => nohup nice nohup nice gh pr merge 7
find . -maxdepth 0 -exec {env,nice} {-n,5,gh} pr merge 7 \; => env nice -n 5 gh pr merge 7
find . -maxdepth 0 -exec {command,-p} command {-p,gh} pr merge 7 \; => command -p command -p gh pr merge 7
find . -maxdepth 0 -exec {command,-p} command {-p,gh} pr merge 7 \; -print => command -p command -p gh pr merge 7
find . -maxdepth 0 \( -exec {command,-p} {gh,pr} merge 7 ';' \) => command -p gh pr merge 7
script -q /dev/null {command,-p} {gh,pr} merge 7 => command -p gh pr merge 7
script -q /dev/null {env,nice} {-n,5,gh} pr merge 7 => env nice -n 5 gh pr merge 7
LATER
c="find . -maxdepth 0 -exec {env,-i} {$G,push} --force origin main \\;"
check_eq "#5128 ps_is_git_push sees the push behind two words in braces that find -exec runs" "yes" "$(asks ps_is_git_push -- "$c")"
c="find . -maxdepth 0 -exec {nohup,nice} {nohup,nice} $G push --force origin main \\;"
check_eq "#5128 ps_is_git_push sees the push typed plain behind two runners in braces that find -exec runs" "yes" "$(asks ps_is_git_push -- "$c")"
c="script -q /dev/null {nice,-n,5} {$G,push} --force origin main"
check_eq "#5128 ps_is_git_push sees the push behind two words in braces that script runs" "yes" "$(asks ps_is_git_push -- "$c")"
check_eq "#5128 control: the braces find fills in stay a word behind a name in braces, in the command find runs and in the line with its braces written out (#5178)" "find . -maxdepth 0 -exec {ls,-la} {} \\;|{ls,-la} '{}'|ls -la '{}'|find . -maxdepth 0 -exec ls -la {} \\;|ls -la '{}'" "$(texts 'find . -maxdepth 0 -exec {ls,-la} {} \;')"
# A name in braces the reading does not model is marked wherever it stands behind such a runner.
while IFS= read -r line; do
  u="$(marks "$line")"
  check_eq "#5128 braces the reading does not model behind a runner are marked: $line" "brace" "${u%%|*}"
done <<'UNMODELED'
{command,-p} {g..g}{h..h} pr merge 7
{exec,-c} {a..c} x
nice {command,-p} {gh,} pr merge 7
find . -maxdepth 0 -exec {a..c} x \;
find . -maxdepth 0 -exec env {-i,g{h,x}} pr merge 7 \;
script -q /dev/null {a..c} x
find . -maxdepth 0 -exec {env,-i} {g..g}{h..h} pr merge 7 \;
script -q /dev/null {command,-p} {a..c} x
UNMODELED
# The braces find hands a program are no name in braces.
while IFS= read -r row; do
  line="${row%% => *}"; want="${row##* => }"
  check_eq "#5128 control: no record is added behind a runner or find -exec: $line" "$want" "$(texts "$line")"
  check_eq "#5128 control: and nothing is marked: $line" "none" "$(marks "$line")"
done <<'PLAIN'
find . -maxdepth 0 -exec gh pr merge 7 \; => find . -maxdepth 0 -exec gh pr merge 7 \;|gh pr merge 7
find . -name x -exec echo {} + => find . -name x -exec echo {} +|echo '{}'
find . -name '*.{js,ts}' -exec ls {} + => find . -name '*.{js,ts}' -exec ls {} +|ls '{}'
ls | xargs -I{} echo {} => ls|xargs -I{} echo {}
PLAIN
# A name in braces at every level of strings handed to bash inside substitutions is expanded
# once at each level. Read again inside the command the braces of each level above make, the
# records doubled with every level: five deep, 188.
nested="$(python3 -c '
q = chr(39)
s = "{a,b} x"
for _ in range(5):
    s = "{a,b} $(bash -c %s)" % (q + s.replace(q, q + chr(92) + q + q) + q)
print(s, end="")')"
n="$(printf '%s' "$nested" | python3 -B "$SW" read | tr -cd '\036' | wc -c | tr -d ' ')"
if [ "${n:-0}" -ge 20 ] && [ "$n" -le 80 ]; then ok; else bad "#5128 names in braces in five strings handed to bash inside one another read in $n records, outside 20 to 80"; fi

# --- a brace expansion among a command's words (claude-config#5178) -------------------------------
# bash and zsh expand braces in every word of a command, not only its name, so `git push
# {--force,origin} main` is a force push and `gh {pr,merge} 7` a merge (measured with bash 3.2.57
# and zsh 5.9). The command as typed stays a record, and the command the shell makes of it, every
# pair in it written out, is one record right after it. One pair of plain words is written out,
# one of them empty where the word has more to it than the braces, with plain characters, a
# tilde, an = or a * or ? around it. Any other form the shells expand is marked, as a name is.
# Each command is held in a variable first: bash 3.2 expands braces it finds in a command
# substitution written inside double quotes, so a row would be handed the words they make.
c="$G push {--force,origin} main"
check_eq "#5178 the command the shell makes of braces among the words is a record after the one typed" "$c|$G push --force origin main" "$(texts "$c")"
c="$G push --for{ce,ce} origin main"
check_eq "#5178 a word spelled across the braces" "$c|$G push --force --force origin main" "$(texts "$c")"
check_eq "#5178 a subcommand the braces make is read as that subcommand" "gh|pr|merge" "$(last_field 'gh {pr,merge} 7')"
c='gh {pr,create} --fill'
check_eq "#5178 ps_is_gh_pr_create sees the create in the record the braces make" "yes" "$(asks ps_is_gh_pr_create -- "$c")"
c="$G {commit,-m} x"
check_eq "#5178 ps_is_git_commit sees the commit a subcommand in braces makes" "yes" "$(asks ps_is_git_commit -- "$c")"
check_eq "#5178 every pair in the command is written out in one record" "p {a,b} x{c,d} {e,f}y z|p a b xc xd ey fy z" "$(texts 'p {a,b} x{c,d} {e,f}y z')"
check_eq "#5178 an empty word in the braces, where the word has more to it" "cp notes.txt{,.bak}|cp notes.txt notes.txt.bak" "$(texts 'cp notes.txt{,.bak}')"
many="p$(printf ' {a,b}%.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40)"
check_eq "#5178 forty words in braces are two records, the one typed and the one they make" "2" "$(printf '%s' "$many" | python3 -B "$SW" read | tr -cd '\036' | wc -c | tr -d ' ')"
# The words the reader writes are the ones a real shell makes: the command typed and the command
# the reader makes of it print the same under bash, and under zsh where the Mac has it, in a
# folder holding nothing a pattern could match.
EMPTY5178="$WORK/empty-5178"; mkdir -p "$EMPTY5178"
while IFS= read -r w; do
  typed="echo $w 7"
  made="$(last_text "$typed")"
  if [ "$made" != "$typed" ]; then ok; else bad "#5178 the braces of $w are written out (the last record is the command as typed)"; fi
  for sh in bash zsh; do
    command -v "$sh" >/dev/null 2>&1 || continue
    check_eq "#5178 $sh makes the words of $w that the reader does" "$(cd "$EMPTY5178" && "$sh" -c "setopt nonomatch 2>/dev/null; $typed" 2>&1)" "$(cd "$EMPTY5178" && "$sh" -c "setopt nonomatch 2>/dev/null; $made" 2>&1)"
  done
done <<'WORDS'
{--force,origin}
--for{ce,ce}
-{f,u}
{pr,merge}
a{b,c}d
{a,b,c}
feature/{a,b}
x:{a,b}@y%z+w-v
--include=*.{ts,tsx}
x?{a,b}
~/{a,b}
{~,x}
HEAD~{1,2}
a={b,c}
--repo={o/a,o/b}
notes.txt{,.bak}
a{,,}b
{,x}y
WORDS
# Where a runner takes an option's value or a word of its own, the braces can make that value and
# the program behind it, and the reader steps over the typed word as the value.
while IFS= read -r row; do
  line="${row%% => *}"; want="${row##* => }"
  check_eq "#5178 the command the shell runs is the last record: $line" "$want" "$(last_text "$line")"
  check_eq "#5178 and it is read as the merge: $line" "gh|pr|merge" "$(last_field "$line")"
done <<'VALUES'
nice -n {5,gh} pr merge 7 => nice -n 5 gh pr merge 7
env -u {X,gh} pr merge 7 => env -u X gh pr merge 7
timeout {5,gh} pr merge 7 => timeout 5 gh pr merge 7
timeout {-s,KILL,5,gh} pr merge 7 => timeout -s KILL 5 gh pr merge 7
caffeinate -t {5,gh} pr merge 7 => caffeinate -t 5 gh pr merge 7
sudo -u {root,gh} pr merge 7 => sudo -u root gh pr merge 7
exec -a {x,gh} pr merge 7 => exec -a x gh pr merge 7
echo 7 | xargs -n {1,gh} pr merge => xargs -n 1 gh pr merge
{nice,-n} {5,gh} pr merge 7 => nice -n 5 gh pr merge 7
env>/dev/null -u {X,gh} pr merge 7 => env >/dev/null -u X gh pr merge 7
X={a,b} nice -n {5,gh} pr merge 7 => X={a,b} nice -n 5 gh pr merge 7
find . -maxdepth 0 {-exec,gh} pr merge 7 \; => gh pr merge 7
script {-q,/dev/null,gh} pr merge 7 => gh pr merge 7
find . -maxdepth 0 -exec gh {pr,merge} 7 \; => gh pr merge 7
bash -c 'gh {pr,merge} 7' => gh pr merge 7
gh pr {merge,7} => gh pr merge 7
gh pr mer{ge,ge} 7 => gh pr merge merge 7
VALUES
check_eq "#5178 a setting in front stays on the command made of the braces" "GH_REPO=o/x>GH_REPO=o/x gh {pr,merge} 7 ; GH_REPO=o/x>GH_REPO=o/x gh pr merge 7" "$(kept 'GH_REPO=o/x gh {pr,merge} 7')"
c="cd /tmp/a && $G push {--force,origin}"
check_eq "#5178 the command made of the braces runs where the one typed does" "- ; $G|push|@/tmp/a ; $G|push|@/tmp/a" "$(records "$c")"
c="$G push {--force,origin} main"
check_eq "#5178 nothing unreadable in braces that are written out" "none" "$(unread "$c")"
check_eq "#5178 the words find -exec runs are read from the line with its braces written out" "find . -name x -exec echo {a,b} {} +|echo '{a,b}' '{}'|find . -name x -exec echo a b {} +|echo a b '{}'" "$(texts 'find . -name x -exec echo {a,b} {} +')"
c="find . -type f -exec sh -c 'echo {a,b}' \\;"
check_eq "#5178 and so are the words of a string a shell is handed by find" "$c|sh -c 'echo {a,b}'|echo {a,b}|echo a b" "$(texts "$c")"
check_eq "#5178 braces behind a runner's own options" "command -p ls {a,b}|command -p ls a b" "$(texts 'command -p ls {a,b}')"
# What the reading does not write out is a record marked as unreadable, the command as typed,
# and each such word is one a real shell makes other words of than the ones typed.
while IFS= read -r w; do
  line="gh pr merge $w"
  u="$(unread "$line")"
  check_eq "#5178 braces among the words that the reading does not model are marked: $line" "brace" "${u%%|*}"
  case "$u" in *"one of its words is written with braces the shell expands"*) ok ;; *) bad "#5178 and the mark says a word is in braces: $line: $u" ;; esac
  grew=no
  for sh in bash zsh; do
    command -v "$sh" >/dev/null 2>&1 || continue
    [ "$(cd "$EMPTY5178" && "$sh" -c "x=VX; echo $w" 2>/dev/null)" = "$w" ] || grew=yes
  done
  check_eq "#5178 and a real shell makes other words of it: $w" "yes" "$grew"
done <<'UNMODELED'
{1..3}
{a..c}
{7..7}
--forc{e..e}
{{7,8},9}
{7,8}{a,b}
{{},7}
{}{7,8}
{7,}
{,7}
{$x,7}
$x{a,b}
${x}{a,b}
{"7",8}
{7\ ,8}
{7,'8 9'}
{7,8},9
{7,$(echo 8)}
{7,`echo 8`}
x{a,b}{
}{a,b}
{"a":1,"b":2}
{a,b}#c
{a,b}^c
UNMODELED
# A name in braces is written out alone and the command it makes is read again, so each command
# made on the way stays a record, and a word in braces that the first pair leaves standing as
# the name is judged as a name: an = in it is a setting to one shell and a program to another.
c='{command,-p} {echo,RAN} x'
check_eq "#5178 the commands a name in braces makes on the way stay records" "$c|command -p|{echo,RAN} x|command -p echo RAN x" "$(texts "$c")"
check_eq "#5178 and nothing of it is marked" "none" "$(marks "$c")"
c='{command,-p} {A=1,gh} pr merge 7'
u="$(marks "$c")"
check_eq "#5178 a word in braces behind a runner the braces make is judged as a name" "brace" "${u%%|*}"
case "$u" in *"its name is written with braces the shell expands"*) ok ;; *) bad "#5178 and the mark says the name is in braces: $c: $u" ;; esac
c='{nice,-n} {5,gh} pr merge 7'
check_eq "#5178 an option's value in braces behind a runner the braces make" "$c|nice -n {5,gh} pr merge 7|nice -n 5 gh pr merge 7" "$(texts "$c")"
while IFS= read -r line; do
  u="$(marks "$line")"
  check_eq "#5178 braces the reading does not model are marked wherever the word stands: $line" "brace" "${u%%|*}"
done <<'PLACES'
nice -n {1..5} gh pr merge 7
env -u {X,g{h,x}} pr merge 7
bash -c 'gh pr merge {7..7}'
if true; then gh pr view {a..c}; fi
find . -maxdepth 0 -exec gh pr merge {7..7} \;
script -q /dev/null git push --forc{e..e} origin main
nice -n {1..5} ls
PLACES
u="$(marks "$(printf 'git log \\\n{1..3}')")"
check_eq "#5178 and on a line a backslash joins to the command" "brace" "${u%%|*}"
check_eq "#5178 a pair a backslash and a line break stand inside is written out as the shell joins it" "p a b" "$(last_text "$(printf 'p {a,\\\nb}')")"
check_eq "#5178 the marked record is the command as typed, after the one that was always there" "git log {1..3}|git log {1..3}" "$(texts 'git log {1..3}')"
# A command holding both a pair the reading writes out and a form it does not is given both: the
# record with the pair written out, which a gate with no override judges, and the mark.
c="$G push {--force,origin} x{1..2}"
check_eq "#5178 what can be written out is, beside a form that cannot" "$G push --force origin x{1..2}" "$(texts "$c" | tr '|' '\n' | sed -n 2p)"
u="$(marks "$c")"
check_eq "#5178 and the command is marked" "brace" "${u%%|*}"
check_eq "#5178 ps_is_git_push sees the push in it" "yes" "$(asks ps_is_git_push -- "$c")"
# A cd whose own words hold braces moves the commands after it to a directory the reading of
# them did not have: bash goes to the first word the braces make and zsh to neither.
u="$(marks 'cd /srv/{a,b} && p')"
check_eq "#5178 a cd whose directory is written with braces is marked" "brace" "${u%%|*}"
# A form the reading cannot write out is marked only where it can change what a gate judges: among
# the words of a command that holds a program the reader reads (gh, git, rtk's own), or in front
# of the name, where it can make the program. Behind any other program it is that program's
# argument and nothing more, so the command reads as it did before: no record added, no mark.
while IFS= read -r line; do
  check_eq "#5178 control: a form not written out behind a program no gate reads adds no record: $line" "$line" "$(texts "$line")"
  check_eq "#5178 control: and is not marked: $line" "none" "$(marks "$line")"
done <<'UNGUARDED'
echo {1..3}
mkdir -p src/{a,b}/{1..3}
ls "$B"/{a,b}
p {a,} {7,8}{a,b} {{7,8},9} $x{a,b}
printf '%s\n' {a..c}
psql -{c..c} 'select 1'
UNGUARDED
# A runner the reading passes over hands its words to the program typed behind it, so the form
# is judged as that program's.
while IFS= read -r line; do
  check_eq "#5178 control: nor behind a runner in front of such a program: $line" "none" "$(marks "$line")"
done <<'PASSED'
nice -n 5 ls x{1..3}
timeout 5 ls x{1..3}
env A=1 ls x{1..3}
xargs -n1 ls x{1..3}
PASSED
# A program the reader reads no command out of is handed its words as arguments, typed plain
# or in braces, and a mention of a gate's program runs none.
while IFS= read -r line; do
  check_eq "#5178 control: nor where a gate's program is an argument or a mention: $line" "none" "$(marks "$line")"
done <<'ARGUMENTS'
flock x.lock git push --forc{e..e} origin main
echo git {1..3}
echo "git" {1..3}
grep -rn "gh pr merge" docs/{a,b}/*.{md,txt}
rg 'git push' src/{a,b}/*.{ts,tsx}
ARGUMENTS
c='ls {a,b} {1..3}'
check_eq "#5178 control: a pair is still written out beside such a form" "$c|ls a b {1..3}" "$(texts "$c")"
check_eq "#5178 control: and the command is not marked" "none" "$(marks "$c")"
# A word whose end the reading cannot tell hides nothing behind it: the words after it cannot be
# told apart either, so braces anywhere from that word on mark the command.
while IFS= read -r line; do
  u="$(marks "$line")"
  check_eq "#5178 braces behind a word whose end cannot be told are marked: $line" "brace" "${u%%|*}"
done <<'UNTOLD'
git commit -m $[$(echo 1)] {--amend,--no-edit}
git push $[$(echo 0)] --forc{e..e} origin main
git push origin main$[$(echo 0)] {--force,-q}
A=$[$(echo 1)] git push --forc{e..e} origin main
A=$[$(echo 1)] nice -n {5,git} push --force origin main
A=$[$(echo 1)] gh pr merg{e..e} 7
>$[$(echo 1)].log git push --forc{e..e} origin main
UNTOLD
# Such a word in front of the name hides no more than one behind it: the name stands where the
# reading of the command found it, and the words behind the name are read from there.
c='A=$[$(echo 1)] git push {--force,origin} main'
case "$(texts "$c")" in *' push --force origin main') ok ;; *) bad "#5178 a pair behind a setting whose end cannot be told is written out: $(texts "$c")" ;; esac
check_eq "#5178 ps_is_git_push sees the push behind such a setting" "yes" "$(asks ps_is_git_push -- "$c")"
c='B=2 A=$[$(echo 1)] git commit {--amend,--no-edit}'
case "$(texts "$c")" in *' commit --amend --no-edit') ok ;; *) bad "#5178 and so is the pair of a commit behind two settings: $(texts "$c")" ;; esac
c='>$[$(echo 1)].log git push {--force,origin} main'
case "$(texts "$c")" in *' push --force origin main') ok ;; *) bad "#5178 and behind a redirection typed first, whose target's end cannot be told: $(texts "$c")" ;; esac
check_eq "#5178 a subcommand in braces behind such a setting is read as that subcommand" "gh|pr|merge" "$(last_field 'A=$[$(echo 1)] gh {pr,merge} 7')"
# Behind a program no gate reads, braces behind such a word are that program's arguments.
while IFS= read -r line; do
  check_eq "#5178 control: braces behind a word whose end cannot be told, behind a program no gate reads: $line" "none" "$(marks "$line")"
done <<'UNTOLD_UNGUARDED'
ls $[$(echo 1)] src/{a,b}
mkdir -p out/$[$(date +%Y)]/{a,b}
A=$[$(echo 1)] ls src/{a,b}/{1..3}
UNTOLD_UNGUARDED
# A command of settings alone runs no program, so braces behind such a word in it make none.
while IFS= read -r line; do
  check_eq "#5178 control: nor in a command of settings alone: $line" "none" "$(marks "$line")"
done <<'UNTOLD_SETTINGS'
A=$[$(echo 1)] B={a,b}
A=$[$(echo 1)]{a,b}
UNTOLD_SETTINGS
c=$'P=(\n# it\'s a list\n"src/{a,b}.ts"\n)\nls "${P[@]}"'
check_eq "#5178 control: nor in an array whose comment holds an apostrophe" "none" "$(marks "$c")"
u="$(marks 'A=$[$(echo 1)]{a,b} git status')"
check_eq "#5178 braces between such a setting and a name are still marked" "brace" "${u%%|*}"
# A heredoc in a substitution is read past whatever its body holds (an apostrophe in a commit
# message), so braces behind it are read as any other word's, and braces in the body stay text.
c=$'git commit -m "$(cat <<\'EOF\'\nfix: it\'s done\nEOF\n)" {--amend,--no-edit}'
case "$(texts "$c")" in *' --amend --no-edit'*) ok ;; *) bad "#5178 a pair behind a heredoc message holding an apostrophe is written out: $(texts "$c")" ;; esac
check_eq "#5178 ps_is_git_commit sees the commit in it" "yes" "$(asks ps_is_git_commit -- "$c")"
check_eq "#5178 and nothing of it is marked" "none" "$(marks "$c")"
c=$'git commit -m "$(cat <<\'EOF\'\nfix: it\'s done (see `x`\nEOF\n)" --amen{d..d}'
u="$(marks "$c")"
check_eq "#5178 a form not written out behind such a message is marked" "brace" "${u%%|*}"
c=$'git commit -m "$(cat <<\'EOF\'\nfix: it\'s {a,b} and {1..3} (so far\nEOF\n)"'
check_eq "#5178 control: braces in a heredoc message holding an apostrophe mark nothing" "none" "$(marks "$c")"
case "$(texts "$c")" in *'--amend'*|*' a b '*) bad "#5178 control: nor are they written out: $(texts "$c")" ;; *) ok ;; esac
# A command the reader reads another command out of (a shell, eval, a sourced file, find, watch,
# script, parallel, a runner left standing as env -S is) runs what its words make, so a form not
# written out among them can make the option that hands a command on, or the program handed,
# with no word of the line naming either. It is marked whatever the words typed name.
while IFS= read -r line; do
  u="$(marks "$line")"
  check_eq "#5178 a form not written out is marked among the words of a command that hands a command on: $line" "brace" "${u%%|*}"
done <<'STRINGS'
env -S 'git push' --forc{e..e} origin main
env -S 'git commit' --amen{d..d} --no-edit
env -S 'git commit' --no-verif{y..y} -m x
env -S 'gh pr merge' {7..7} --admin
env -{S..S} 'git push --force origin main'
nohup env -S 'git push' --forc{e..e} origin main
find . -maxdepth 0 -exec env -S 'git push' --forc{e..e} origin main \;
find . -maxdepth 0 -exe{c..c} sh -c 'git push --force origin main' \;
watch -{n..n} 1 'git push --force origin main'
env -S'git push' --forc{e..e} origin main
env -S"git push" --forc{e..e} origin main
env -Sgit push --forc{e..e} origin main
env "-Sgit push" --forc{e..e} origin main
env -iS'git push' --forc{e..e} origin main
env -S'gh pr' merg{e..e} 7 --admin
env -Sgh pr merg{e..e} 7
find . -maxdepth 0 -exe{c..c} "$E"git push --force origin main \;
find . -maxdepth 0 -exe{c..c} sh -c "$X" \;
find . -maxdepth 0 -exec {g..g}{i..i}t push --force origin main \;
find . -maxdepth 0 -exec echo {1..3} \;
watch -{n..n} 1 "$E"'git push --force origin main'
watch {g..g}{i..i}t push --force origin main
watch -{n..n} 1 'ls -la'
script -q /dev/null {g..g}{i..i}t push --force origin main
sh -{c..c} "$X"
bash ./wrap{p..p}er.sh
source ./wrap{p..p}er.sh
eval "$X" {a..b}
STRINGS
# The time to read braces grows with their count, behind a word whose end cannot be told and
# in one word alike: looked for from each brace in turn, it grew with the square, and each of
# these took over twenty seconds where the limit is five. Both are one word of braces, since
# the cut of the line into commands has a cost of its own for each word that begins with one.
# The program is set to a name first, since bash 3.2 expands braces in a program handed to a
# command inside a substitution.
cost5178="$(python3 -B -c '
import importlib.util, sys, time
spec = importlib.util.spec_from_file_location("sw", sys.argv[1]); sw = importlib.util.module_from_spec(spec); spec.loader.exec_module(sw)
took = []
for text in ("git log $[$(echo 1)] " + "{x" * 50000, "echo " + "{" * 40000 + ",}"):
    start = time.perf_counter()
    sw._records(text, "", 0)
    spent = time.perf_counter() - start
    took.append("ok" if spent < 5 else "%.0f s" % spent)
print(" ".join(took))' "$SW")"
check_eq "#5178 braces by the thousand are read in time that grows with their count" "ok ok" "$cost5178"
# A comma or two dots between two pairs of braces make no expansion in either shell, so a range
# of reflog entries and gh's own placeholders are no such word.
while IFS= read -r line; do
  check_eq "#5178 control: a comma or dots between two pairs add no record: $line" "$line" "$(texts "$line")"
  check_eq "#5178 control: and mark nothing: $line" "none" "$(marks "$line")"
  w="${line##* }"
  for sh in /bin/bash /bin/zsh; do
    [ -x "$sh" ] || continue
    check_eq "#5178 control: and $sh makes one word of $w" "$w" "$(cd "$EMPTY5178" && "$sh" -c "echo $w" 2>&1)"
  done
done <<'BETWEEN'
git diff HEAD@{1}..HEAD@{0}
git log @{u}..@{push}
git log stash@{0}..stash@{1}
gh api repos/{owner}/{repo}/compare/main...{branch}
git show {a}b,c{d}
BETWEEN
while IFS= read -r line; do
  u="$(marks "$line")"
  check_eq "#5178 a pair with its comma or dots inside it is still marked beside such a word: $line" "brace" "${u%%|*}"
done <<'INSIDE'
git add x{1}..{3,4}
git add {a}{b,c}
git log {a,{b}}
git log @{1}..{2..3}
INSIDE
# A git command that only reads (diff, log, show, status, ls-files) takes revisions and paths
# behind its subcommand, so a form not written out there is left as typed where the word begins
# with plain text no option begins with: every word its braces make begins with that text, so
# none of them is an option. The words of rtk's own reading are judged the same.
while IFS= read -r line; do
  check_eq "#5178 control: a word that begins plain behind a git command that only reads adds no record: $line" "$line" "$(texts "$line")"
  check_eq "#5178 control: and is not marked: $line" "none" "$(marks "$line")"
done <<'READS'
git show HEAD~{0..2}
git --no-pager show HEAD^{0..2}
git diff main -- src/{a,b}/{x,y}.ts
git log --oneline -- docs/{a,b}/{1..3}.md
rtk ls src/{a,b}/{1..3}
READS
# Still marked: a word with nothing plain in front of its braces or one that begins as an
# option does, a word behind --output (the file git writes), braces among git's own options, a
# subcommand whose words a gate judges (add, push), gh, and a word of rtk's with no plain start.
while IFS= read -r line; do
  u="$(marks "$line")"
  check_eq "#5178 a form not written out stays marked where it can change what a gate judges: $line" "brace" "${u%%|*}"
done <<'JUDGED'
git show {a..c}
git show HEAD~{0..2} --outpu{t..t}=x
git diff --output out/{a,b}/{1..3}
git -C repo{1..2} show HEAD~{0..2}
git show +x{1..2}
git log --pretty=format:{1..3}
git show {a1..b2}
git show {a..c..2}
git show {1..5..2}
git show {A..c}
git show {...a}
git show {$x..$y}
git add packages/{web,api}/src/*.{ts,tsx}
git push origin fea{t..t}:ma{i..i}n
gh pr merge 7{0..1}
rtk echo {1..3}
rtk init --sho{w..w}
JUDGED
# The ends of a sequence are whole numbers or one character each, so two dots between ends of
# two or more characters with no digit among them make no sequence in either shell: the word is
# one word, a pretty format among them, and nothing is marked.
while IFS= read -r line; do
  check_eq "#5178 control: two dots between ends no sequence has add no record: $line" "$line" "$(texts "$line")"
  check_eq "#5178 control: and mark nothing: $line" "none" "$(marks "$line")"
  w="${line##* }"
  for sh in /bin/bash /bin/zsh; do
    [ -x "$sh" ] || continue
    check_eq "#5178 control: and $sh makes one word of $w" "$w" "$(cd "$EMPTY5178" && "$sh" -c "echo $w" 2>&1)"
  done
done <<'NOSEQ'
git log --pretty=format:{%h..%s}
git log --format={%an..%ae}
git show {ab..cd}
git show {a..cd}
git show {aa..a}
git show {-a..-c}
git push origin {x..yy}:main
NOSEQ
# braces_written writes each command's pairs out in the command's own place in the line, so a
# reading that follows where a command's output goes reads what the shells run.
written(){ # written <line>: the line with its pairs written out, asked until there are none
  python3 -B -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("sw", sys.argv[1]); sw = importlib.util.module_from_spec(spec); spec.loader.exec_module(sw)
line, out = sys.argv[2], []
for _ in range(6):
    line = sw.braces_written(line)
    if line is None:
        break
    out.append(line)
sys.stdout.write(" ; ".join(out) or "none")' "$SW" "$1"
}
check_eq "#5178 a pair is written out in its command's place in a pipeline" "echo ab ac | cat" "$(written 'echo a{b,c} | cat')"
check_eq "#5178 and a name a pair makes, after a cd" "cd . && echo echo x" "$(written 'cd . && ech{o,o} x')"
check_eq "#5178 a command in a substitution is written out before the one that holds it" \
  'echo {a,b} $(echo c d) ; echo a b $(echo c d)' "$(written 'echo {a,b} $(echo {c,d})')"
check_eq "#5178 control: a pair in quotes is written out nowhere" "none" "$(written "echo 'a{b,c}' | cat")"
check_eq "#5178 control: a line with no pair is not written again" "none" "$(written 'echo a | cat')"
for line in 'echo a{b,c} | cat' 'cd . && ech{o,o} x' 'echo {a,b} $(echo {c,d})' 'echo x{1,2} > /dev/null; echo y{a,b}'; do
  last="$(written "$line")"; last="${last##* ; }"
  for sh in /bin/bash /bin/zsh; do
    [ -x "$sh" ] || continue
    check_eq "#5178 $sh prints the same for the line written out: $line" \
      "$(cd "$EMPTY5178" && "$sh" -c "$line" 2>&1)" "$(cd "$EMPTY5178" && "$sh" -c "$last" 2>&1)"
  done
done
# Every word the shape test says holds no expansion, over a small alphabet, is one word to both
# shells: none it lets through is expanded.
python3 -B -c '
import importlib.util, itertools, sys
spec = importlib.util.spec_from_file_location("sw", sys.argv[1]); sw = importlib.util.module_from_spec(spec); spec.loader.exec_module(sw)
words = ["".join(w) for k in range(1, 7) for w in itertools.product("{},.a", repeat=k)]
quiet = [w for w in words if not sw._pair_may_expand(w)]
open(sys.argv[2], "w").write("".join("eval \x27echo %s\x27 2>/dev/null || echo PARSE-ERROR\n" % w for w in quiet))
open(sys.argv[3], "w").write("".join(w + "\n" for w in quiet))
print(len(words), len(quiet))' "$SW" "$WORK/shape-5178.sh" "$WORK/shape-5178.txt" > "$WORK/shape-5178.count"
read -r all5178 quiet5178 < "$WORK/shape-5178.count"
if [ "${all5178:-0}" -eq 19530 ] && [ "${quiet5178:-0}" -ge 10000 ]; then ok; else bad "#5178 the shape test was asked about $all5178 words and let $quiet5178 through"; fi
# zsh does not parse some of the words (a } where it reads one as a reserved word), so each is
# run by an eval of its own, and a word it cannot parse is one it does not expand.
for sh in /bin/bash /bin/zsh; do
  [ -x "$sh" ] || continue
  check_eq "#5178 $sh expands no word the shape test lets through" "$quiet5178 of $quiet5178:" "$(cd "$EMPTY5178" && "$sh" "$WORK/shape-5178.sh" 2>/dev/null | awk '
    FILENAME == ARGV[1] { want[FNR] = $0; n = FNR; next }
    { m = FNR; if ($0 != want[FNR] && $0 != "PARSE-ERROR") grew = grew " " want[FNR] }
    END { print m " of " n ":" substr(grew, 1, 200) }' "$WORK/shape-5178.txt" -)"
done
# Every word either shell makes of braces with plain text in front of them begins with that
# text, over the words of the same alphabet the shape test says may expand.
loud5178="$(python3 -B -c '
import importlib.util, itertools, sys
spec = importlib.util.spec_from_file_location("sw", sys.argv[1]); sw = importlib.util.module_from_spec(spec); spec.loader.exec_module(sw)
loud = [w for w in ("".join(w) for k in range(1, 7) for w in itertools.product("{},.a", repeat=k)) if sw._pair_may_expand(w)]
open(sys.argv[2], "w").write("".join("eval \x27echo ab/%s\x27 2>/dev/null || echo PARSE-ERROR\n" % w for w in loud))
print(len(loud))' "$SW" "$WORK/head-5178.sh")"
if [ "${loud5178:-0}" -ge 1000 ]; then ok; else bad "#5178 the plain start test was asked about $loud5178 words"; fi
for sh in /bin/bash /bin/zsh; do
  [ -x "$sh" ] || continue
  check_eq "#5178 every word $sh makes of braces behind plain text begins with that text" "$loud5178:" "$(cd "$EMPTY5178" && "$sh" "$WORK/head-5178.sh" 2>/dev/null | awk '
    { n++; if ($0 != "PARSE-ERROR") for (i = 1; i <= NF; i++) if (substr($i, 1, 3) != "ab/") { off = off " " $0; break } }
    END { print n ":" substr(off, 1, 200) }')"
done
# Braces the shells expand nothing of, and braces where no shell expands any, add no record and
# mark nothing.
while IFS= read -r line; do
  check_eq "#5178 control: no braces a shell expands, so no record is added: $line" "$line" "$(texts "$line")"
  check_eq "#5178 control: and nothing is marked: $line" "none" "$(marks "$line")"
done <<'PLAIN'
p '{a,b}' "{c,d}"
p \{a,b\}
p \{a,b}
p {a,b\}
p {a\,b}
p {a} {a,b
p ${x} ${x:-a,b} $${a,b}
p {} x{}y,z
p {},{} a{},{}b {}a,b}
p stash@{0} HEAD@{1} @{u}
curl -s -d '{"a":1,"b":2}' https://example.invalid/x
gh api repos/o/x/issues -f body='{"a":1,"b":[2,3]}'
awk '{print $1, $2}' notes.txt
jq '{a: .a, b: .b}' x.json
gh pr merge 7 --body "{a,b} and {1..3}"
[[ abb =~ ^ab{1,3}$ ]]
[[ $x == {a,b} ]]
for i in {1..3}
for f in src/{a,b}/{c,d}.txt
select s in {a,b}
case {a,b} in
X={a,b} p
X={1..3} Y={a,b} p x
X={a,b}
p > out{1,2}.txt
p 2>err{1..3}.txt x
cat <<< {a,b}
p $((1 + 2)) $[ 3 ]
xargs -I{} echo {}
PLAIN
# The {} that find and xargs fill in is two characters no shell expands, with a comma beside
# it or without, so a string a shell is handed may hold them.
for line in "xargs -I{} sh -c 'echo {},{}'" "find . -type f -exec sh -c 'echo {},{}' \\;"; do
  check_eq "#5178 control: the braces find and xargs fill in are no expansion with a comma between them: $line" "none" "$(marks "$line")"
done
check_eq "#5178 control: braces in a comment add no record" "p one" "$(texts 'p one # {a,b} {1..3}')"
check_eq "#5178 control: and mark nothing" "none" "$(marks 'p one # {a,b} {1..3}')"
c="$(printf "cat <<'EOF'\np {a,b} {1..3}\nEOF")"
check_eq "#5178 control: braces in a heredoc body nothing runs mark nothing" "none" "$(marks "$c")"
check_eq "#5178 control: nor add a record" "cat <<'EOF'" "$(texts "$c")"
# Reading braces only ever adds records: every record of the reading that expands none stands,
# in its order, in the reading that does, over a table of settings and runners in front, programs
# and words in braces. The program is set to a name first: bash 3.2 expands the braces of a
# quoted program where it is a command's argument inside a substitution, and runs it once for
# each word they make.
kept5178="$(python3 -B -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("sw", sys.argv[1]); sw = importlib.util.module_from_spec(spec); spec.loader.exec_module(sw)
fronts = ("", "A=1 ", "A=$[$(echo 1)] ", "cd /tmp/a && ", "nice -n 5 ", "{nice,-n} {5,x} ", "true | ")
programs = ("git push", "git show", "gh pr merge 7", "rtk ls", "ls", "echo", "find . -exec git add", "watch -n 1 ls",
            "env -S \x27git push\x27", "bash -c \x27git log {a,b} {1..3}\x27", "{git,-P} log", "cd")
words = ("{a,b}", "x{1..3}", "--forc{e..e}", "{--force,origin}", "{a,{b,c}}", "$x{a,b}", "\x27{a,b}\x27", "HEAD~{0..2}",
         "{}", "{a}b,c{d}", "$[$(echo 1)] {a,b}", "src/{a,b}/{x,y}.ts")
lost, grew, n = [], 0, 0
for line in (f + p + " " + w + " main" for f in fronts for p in programs for w in words):
    plain, read = sw._records(line, "", 0, braces=False)[0], sw._records(line, "", 0)[0]
    n, grew, rest = n + 1, grew + (len(read) > len(plain)), iter(read)
    if not all(any(r == kept for r in rest) for kept in plain):
        lost.append(line)
print("%d lost of %d, %s%s" % (len(lost), n, "some grew" if grew > 100 else "only %d grew" % grew, "".join(": " + x for x in lost[:1])))' "$SW")"
check_eq "#5178 every record of the reading that expands no braces is in the one that does" "0 lost of 1008, some grew" "$kept5178"
# every_command, the reading the gates written in python take, gives the same records.
c='gh {pr,merge} 7'; d='git log {1..3}'
check_eq "#5178 every_command gives the command made of the braces, and the mark" "[('', 'gh {pr,merge} 7', '', '', 0), ('', 'gh pr merge 7', '', '', 0)] [('git log {1..3}', '', False), ('git log {1..3}', 'brace', True)]" "$(python3 -B -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("sw", sys.argv[1]); sw = importlib.util.module_from_spec(spec); spec.loader.exec_module(sw)
print(sw.every_command(sys.argv[2]), [(t, w, y == sw.WHY_BRACE_WORD) for _d, t, w, y, _n in sw.every_command(sys.argv[3])])' "$SW" "$c" "$d")"

# --- a redirection written in front of the command word (claude-config#2235) ----------------------
# The shell takes every redirection out of a command before it finds the command's name, so
# `2>/dev/null log show` runs log. The reader took the redirection for the name: a target holding a
# slash read as a script run by its path (`direct`), which check-wrapped-commands.sh refuses beside
# git, gh or rtk, and `>/dev/null $G push` was a command named >/dev/null, so no push to any gate.
# The targets are /dev/null wherever the shape allows: these strings are read, never run, and a
# fixed path in the temp folder reads to test-suite-scratch-isolation.sh as one two runs could share.
# Every case is also read by a copy of the reader whose past_redirects passes nothing over, and must
# read otherwise there, so each one is seen failing on the reading it replaces; a control reads the
# same in both.
LOOSE2235="$WORK/loose2235/lib"
python3 -B "$DIR/lib/loose-reader.py" "$DIR" "$WORK/loose2235" redirects
check_eq "#2235 the copy that passes no redirection over was made from the reader" "0" "$?"
redir_read(){ # redir_read <reader> <tool|wrap> <command>
  case "$2" in
    tool) printf '%s' "$3" | python3 -B "$1" tool | tr '\035\037' '|,' ;;
    wrap) printf '%s' "$3" | python3 -B "$1" read | python3 -c '
import sys
print(" ; ".join(r.split("\x1c")[8].replace("\x1d", "|") or "-" for r in sys.stdin.read().split("\x1e") if r))' ;;
    assigns) printf '%s' "$3" | python3 -B "$1" read | python3 -c '
import sys
print(sys.stdin.read().split("\x1e")[0].split("\x1c")[6].replace("\n", ","))' ;;
  esac
}
redir(){ # redir <name> <expected> <tool|wrap> <command>
  local loose
  check_eq "#2235 $1" "$2" "$(redir_read "$SW" "$3" "$4")"
  loose="$(redir_read "$LOOSE2235/shell-words.py" "$3" "$4")"
  if [[ "$loose" != "$2" ]]; then ok; else bad "#2235 and the copy that passes no redirection over reads it otherwise: $1 (it read '$loose' too)"; fi
}
redir_same(){ # redir_same <name> <expected> <tool|wrap> <command>
  check_eq "#2235 control: $1" "$2" "$(redir_read "$SW" "$3" "$4")"
  check_eq "#2235 control, and the copy reads it the same: $1" "$2" "$(redir_read "$LOOSE2235/shell-words.py" "$3" "$4")"
}
redir "an error redirection glued to its target" "$G|push||" tool "2>/dev/null $G push"
redir "an output redirection, its target the next word" "$G|push||origin" tool "> /dev/null $G push origin"
redir "an append glued to its target" "gh|pr|merge|7" tool ">>/dev/null gh pr merge 7"
redir "an append with a descriptor, its target the next word" "$G|push||" tool "2>> /dev/null $G push"
redir "a descriptor duplicated" "gh|pr|merge|7" tool "2>&1 gh pr merge 7"
redir "both streams, glued" "$G|push||" tool "&>/dev/null $G push"
redir "both streams, the next word" "$G|push||" tool "&> /dev/null $G push"
redir "input, glued" "$G|push||" tool "</dev/null $G push"
redir "input, the next word" "gh|pr|create|--fill" tool "< /dev/null gh pr create --fill"
redir "an output that overrides noclobber" "$G|push||" tool ">|/dev/null $G push"
redir "several in front" "$G|push||" tool "2>/dev/null >/dev/null $G push"
redir "a quoted target holding a space" "$G|push||" tool "2>\"/tmp/a b.log\" $G push"
redir "a target made by a substitution holding a space" "$G|push||" tool ">\$(mktemp -d)/x $G push"
redir "an assignment, then a redirection" "gh|pr|merge|7" tool "GH_TOKEN=x 2>/dev/null gh pr merge 7"
redir "a redirection, then an assignment" "gh|pr|merge|7" tool "2>/dev/null GH_TOKEN=x gh pr merge 7"
redir "and the assignments either side of it are each kept" "A=1,GH_TOKEN=x,B=2" assigns "A=1 2>/dev/null GH_TOKEN=x >/dev/null B=2 gh pr merge 7"
redir "and an assignment behind env, past a redirection" "GH_TOKEN=x" assigns "env >/dev/null GH_TOKEN=x gh pr merge 7"
redir "behind a reserved word" "$G|push||" tool "then 2>/dev/null $G push"
redir "behind a runner" "$G|push||" tool "nohup >/dev/null $G push"
redir "in front of rtk's own subcommand" "rtk|init||-g" tool "2>/dev/null rtk init -g"
redir "a program after a target holding a slash is no script file" "-" wrap "2>/dev/null log show"
redir "a script after a redirection, its target the next word, is seen" "direct|it runs the script file ./build.sh, whose commands are in the file, not the command" wrap "> /dev/null ./build.sh"
redir "nor after input glued to its target" "-" wrap "</dev/null cat"
redir "a shell's string read past it" "bash -c ; -" wrap "2>/dev/null bash -c '$G push'"
redir "a script run by its path is still one, named by its own path" "direct|it runs the script file ./build.sh, whose commands are in the file, not the command" wrap "2>/dev/null ./build.sh"
redir_same "a program after a redirection, its target the next word" "-" wrap "> /dev/null ls -la"
redir_same "a quoted operator is a word, not a redirection" "" tool "'>' $G push"
redir_same "a quoted redirection is the command's name" "" tool "\"2>/x\" $G push"
# Until claude-config#3322 this one was handed on among the push's words; the copy that reads as
# before #2235 still hands it on, so it is no redir_same any more (the #3322 cases below hold it).
check_eq "#2235 control: a redirection after the command's name is no word of the push (#3322)" "$G|push||" "$(redir_read "$SW" tool "$G push 2>/dev/null")"
redir_same "a descriptor number alone is a program's name" "" tool "2 $G push"

# The words a caller split itself (claude-config#2235): gh_issue_scan.py cuts a command with
# shell_tokens, push-scope.sh's add reader with shlex.split, and each hands its words to
# tool_command, which writes them back as text with rejoin. Quoted there, `2>` and `>` were words,
# so the command was named 2> and no create, comment or add was seen. Each case is also read by a
# copy whose rejoin quotes every word, and the token cases with a digit by a copy whose
# shell_tokens cuts the digit from its operator, and must read otherwise in each.
python3 -B "$DIR/lib/loose-reader.py" "$DIR" "$WORK/loose-rejoin" rejoin
check_eq "#2235 the copy whose rejoin quotes every word was made from the reader" "0" "$?"
python3 -B "$DIR/lib/loose-reader.py" "$DIR" "$WORK/loose-glue" glue
check_eq "#2235 the copy whose shell_tokens cuts a descriptor off was made from the reader" "0" "$?"
words_read(){ # words_read <reader> <split|tokens|cut> <command>
  python3 -B -c '
import importlib.util, shlex, sys
spec = importlib.util.spec_from_file_location("sw", sys.argv[1])
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)
if sys.argv[2] == "cut":
    print(",".join(sw.shell_tokens(sys.argv[3])))
    sys.exit(0)
words = shlex.split(sys.argv[3]) if sys.argv[2] == "split" else sw.shell_tokens(sys.argv[3])
found = sw.tool_command(words)
print("|".join(found[:3]) if found else "")' "$1" "$2" "$3"
}
words(){ # words <name> <expected> <split|tokens|cut> <command> <loose copy>...
  local name="$1" want="$2" how="$3" cmd="$4" copy got
  shift 4
  check_eq "#2235 $name" "$want" "$(words_read "$SW" "$how" "$cmd")"
  for copy in "$@"; do
    got="$(words_read "$WORK/loose-$copy/lib/shell-words.py" "$how" "$cmd")"
    if [[ "$got" != "$want" ]]; then ok; else bad "#2235 and the $copy copy reads it otherwise: $name (it read '$got' too)"; fi
  done
}
words "shell_tokens keeps a descriptor glued to its operator" "2>,/dev/null,gh" cut "2>/dev/null gh" glue
words_same(){ # words_same <name> <expected> <split|tokens|cut> <command>
  local copy
  check_eq "#2235 control: $1" "$2" "$(words_read "$SW" "$3" "$4")"
  for copy in rejoin glue; do
    check_eq "#2235 control, and the $copy copy reads it the same: $1" "$2" "$(words_read "$WORK/loose-$copy/lib/shell-words.py" "$3" "$4")"
  done
}
words_same "shell_tokens: a number then a space is a word of its own" "2,>,/dev/null,gh" cut "2 >/dev/null gh"
words_same "shell_tokens: a number inside a word is that word's" "a2,>,x" cut "a2>x"
words "tokens: an error redirection glued to its target" "gh|issue|create" tokens "2>/dev/null gh issue create --title T" rejoin glue
words "tokens: a descriptor duplicated" "gh|pr|merge" tokens "2>&1 gh pr merge 7" rejoin glue
words "tokens: behind an assignment" "gh|pr|merge" tokens "A=1 2>/dev/null gh pr merge 7" rejoin glue
words "tokens: behind a runner" "$G|push|" tokens "nohup 2>/dev/null $G push" rejoin glue
words "tokens: an output redirection, its target the next word" "gh|pr|comment" tokens "> /dev/null gh pr comment 7" rejoin
words "tokens: input glued to its target" "$G|add|" tokens "</dev/null $G add -A" rejoin
words "split: an error redirection is one word" "$G|add|" split "2>/dev/null $G add -A" rejoin
words "split: an output redirection, its target the next word" "gh|issue|comment" split "> /dev/null gh issue comment 7" rejoin
words_same "tokens: a number then a space is a command named 2" "" tokens "2 >/dev/null gh issue create"
words_same "tokens: a redirection after the name stays the command's" "gh|issue|comment" tokens "gh issue comment 2 > /dev/null"
words_same "tokens: a runner's option value is no redirection" "gh|pr|merge" tokens "sudo -p '>' gh pr merge 7"
words_same "split: a quoted operator is the command's name" "" split "'>' gh pr merge 7"

# --- the scan ----------------------------------------------------------------------------------
scan(){ out="$(python3 -B "$SCAN" "$1" 2>&1)"; rc=$?; }
scan "$DIR"
check_eq "no hook reads a gh or git subcommand by word position" "0" "$rc"
[ "$rc" -eq 0 ] || printf '%s\n' "$out"
case "$out" in *"findings=0"*) ok ;; *) bad "and the scan says how many hooks it read: $out" ;; esac

# Seen failing: each shape a hand written reading took before #1188, one fixture hook apiece.
F="$WORK/hooks"; mkdir -p "$F/lib"
cat > "$F/position.sh" <<'SH'
#!/usr/bin/env bash
# gh pr create in a comment is not a reading
[ "${w[0]##*/}" = "gh" ] || return 1
grep -Eq '(^|/)gh[[:space:]]+pr[[:space:]]+(create|edit)' <<< "$heads"
SH
cat > "$F/lib/position.py" <<'PY'
if at_head and tokens[i + 1 : i + 3] == ["issue", "create"]:
    pass
if toks[i + 1] in ("pr", "api"):
    pass
elif head == "git":
    pass
PY
cat > "$F/marked.sh" <<'SH'
[ "$t" = "git" ] || return 1   # gh-reader: smuggled past the scan
SH
# The crude reading's own test of a word against the program's name (lib/push-scope.sh
# ps__crude_names) is the same comparison behind a function's name, so a hook that calls it reads
# by word position as one that writes the comparison out does (claude-config#5347).
cat > "$F/helper.sh" <<'SH'
if ps__crude_names "${w[0]}" git && [ "${w[1]}" = push ]; then pushes=1; fi
ps__crude_names "$t" "$tool" || return 1   # gh-reader: smuggled past the scan
SH
scan "$F"
check_eq "a hook reading by word position fails the scan" "1" "$rc"
for want in "position.sh:3:" "position.sh:4:" "lib/position.py:1:" "lib/position.py:3:" "lib/position.py:5:" "marked.sh:1: carries gh-reader: outside" \
            "helper.sh:1: compares a word with the program's name" "helper.sh:2: carries gh-reader: outside"; do
  case "$out" in *"$want"*) ok ;; *) bad "the scan names $want: $out" ;; esac
done
case "$out" in *"position.sh:2:"*) bad "a comment naming the command is not a reading: $out" ;; *) ok ;; esac
case "$out" in *"findings=8"*) ok ;; *) bad "exactly the eight readings are flagged: $out" ;; esac

# --- a redirection glued to a word or written among the words, and a function's body (#3252) ------
# The shell ends a word at a redirection's operator and takes every redirection out of a command
# before it reads the words, so `$G>/dev/null push`, `$G 2>/dev/null push` and `$G push>/dev/null`
# each run a push. The reader took the first for a program named $G>/dev/null, the second for a
# subcommand named 2>/dev/null and the third for one named push>/dev/null, so no gate asking for a
# push saw one. The same for a runner (`env>/dev/null`), a redirection among a runner's options, a
# cd, and the words a caller split itself. A function's body was unread twice over: its first
# command was a program named f(), and a body written as a subshell was one command whole. These
# strings are read, never run.
each_tool(){ # each_tool <command>: the tool reading of every record, " ; " between them
  printf '%s' "$1" | python3 -B "$SW" read | python3 -c '
import sys
print(" ; ".join(r.split("\x1c")[7].rstrip("\n").replace("\x1d", "|").replace("\x1f", ",") or "-" for r in sys.stdin.read().split("\x1e") if r.strip("\n")))'
}
each_dir(){ # each_dir <command>: the directory of every command, " ; " between them
  printf '%s' "$1" | python3 -B "$SW" commands | python3 -c '
import sys
print(" ; ".join(r.split("\x1f")[0] or "-" for r in sys.stdin.read().split("\x1e") if r.strip("\n")))'
}
words_of(){ printf '%s' "$1" | python3 -B "$SW" words | tr '\037' ','; }
# The words each is read with hold no redirection since claude-config#3322 (below): until then one
# passed over was handed on after the last word, and one after the subcommand where it stood.
check_eq "#3252 a redirection glued to the name" "$G|push||origin,main" "$(reading "$G>/dev/null push origin main")"
check_eq "#3252 an append glued to the name" "$G|push||" "$(reading "$G>>log push")"
check_eq "#3252 both streams glued to the name" "$G|push||" "$(reading "$G&>/dev/null push")"
check_eq "#3252 a copied descriptor glued to the name" "$G|push||" "$(reading "$G>&2 push")"
check_eq "#3252 input glued to the name" "$G|push||" "$(reading "$G</dev/null push")"
check_eq "#3252 a redirection of its own between the name and the subcommand" "$G|push||origin,main" "$(reading "$G 2>/dev/null push origin main")"
check_eq "#3252 an operator and its target between the name and the subcommand" "$G|push||origin,main" "$(reading "$G > /dev/null push origin main")"
check_eq "#3252 a redirection glued to the subcommand" "$G|push||origin,main" "$(reading "$G push>/dev/null origin main")"
check_eq "#3252 a redirection glued to the last word" "$G|push||origin,main" "$(reading "$G push origin main>/dev/null")"
check_eq "#3252 gh, glued to the name" "gh|pr|merge|7" "$(reading 'gh>/dev/null pr merge 7')"
check_eq "#3252 gh, glued to the subcommand" "gh|pr|merge|7" "$(reading 'gh pr>/dev/null merge 7')"
check_eq "#3252 gh, glued to the action" "gh|pr|merge|7" "$(reading 'gh pr merge>/dev/null 7')"
check_eq "#3252 gh, a redirection of its own before the subcommand" "gh|pr|merge|7" "$(reading 'gh 2>/dev/null pr merge 7')"
check_eq "#3252 glued to rtk in front" "$G|push||" "$(reading "rtk>/dev/null $G push")"
check_eq "#3252 glued to env in front" "$G|push||" "$(reading "env>/dev/null $G push")"
check_eq "#3252 a redirection before a runner's positional" "$G|push||" "$(reading "timeout 2>/dev/null 30 $G push")"
check_eq "#3252 a redirection before a runner's option" "gh|pr|merge|7" "$(reading 'env 2>/dev/null -u X gh pr merge 7')"
check_eq "#3252 a redirection before rtk's own subcommand" "rtk|init||-g" "$(reading 'rtk 2>/dev/null init -g')"
check_eq "#3252 a shell's string read past a redirection glued to the shell" "bash -c ; -" "$(redir_read "$SW" wrap "bash>log -c '$G push'")"
check_eq "#3252 and the push in that string is read" "- ; $G|push||" "$(each_tool "bash>/dev/null -c '$G push'")"
check_eq "#3252 a program with a redirection glued on is no wrapper" "-" "$(redir_read "$SW" wrap "$G>>log push")"
# A real script file with a redirection glued on is reported by its true name, never by the kept
# report below, which would name a file called ./build.sh>log (the lessons review at 6909f22).
check_eq "#3252 a script file with a redirection glued on keeps its true name" "direct|it runs the script file ./build.sh, whose commands are in the file, not the command" "$(redir_read "$SW" wrap "./build.sh>log")"
# Kept as it was: a glued redirection holding a slash made the name read as a script file, which
# check-wrapped-commands.sh refuses beside git, gh or rtk. The report stays, word for word, beside
# the true reading, until Dan decides whether that refusal goes (glued_script).
check_eq "#3252 kept: a redirection holding a slash glued to the name is still reported as a script file" "direct|it runs the script file $G>/dev/null, whose commands are in the file, not the command" "$(redir_read "$SW" wrap "$G>/dev/null push")"
check_eq "#3252 kept: and read as the push it is beside that" "$G|push||" "$(each_tool "$G>/dev/null push")"
check_eq "#3252 kept: a shell so written is still reported as one, its string read after it" "direct|it runs the script file bash>/dev/null, whose commands are in the file, not the command ; -" "$(redir_read "$SW" wrap "bash>/dev/null -c '$G push'")"
check_eq "#3252 kept: a program in a system folder was never a script file, glued or not" "-" "$(redir_read "$SW" wrap "/usr/bin/$G>/dev/null status")"
check_eq "#3252 a cd with a redirection glued on moves the commands after it" "- ; /x" "$(each_dir "cd>/dev/null /x && $G push")"
check_eq "#3252 the first command of a function's body" "$G|push||" "$(reading "f() { $G push")"
check_eq "#3252 and behind the function keyword" "gh|pr|merge|7" "$(reading 'function f { gh pr merge 7')"
check_eq "#3252 a body that is one command, as zsh takes it" "$G|push||" "$(reading "f() $G push")"
check_eq "#3252 a body written as a subshell is read a command at a time" "$G|push|| ; -" "$(each_tool "f() ( $G push ); f")"
check_eq "#3252 and every command of it" "- ; $G|push||origin ; -" "$(each_tool "f() ( true; $G push origin ); f")"
check_eq "#3252 and a shell fed by a pipe inside it is seen" "- ; bash|it reads its commands from its input (a pipe, a here string, a heredoc or a file) ; -" "$(redir_read "$SW" wrap 'f() ( sort ok.sh | bash ); f')"
check_eq "#3252 words a caller split with shlex: glued to the name" "$G|push|" "$(words_read "$SW" split "$G>/dev/null push")"
check_eq "#3252 words a caller split with shlex: glued to the subcommand" "$G|push|" "$(words_read "$SW" split "$G push>/dev/null origin")"
check_eq "#3252 words a caller split with shlex: glued to a runner" "gh|pr|merge" "$(words_read "$SW" split 'env>/dev/null gh pr merge 7')"
check_eq "#3252 tokens: an operator and its target before the subcommand" "gh|pr|merge" "$(words_read "$SW" tokens 'gh > /dev/null pr merge 7')"
check_eq "#3252 tokens: glued to the name" "gh|issue|create" "$(words_read "$SW" tokens 'gh>/dev/null issue create --title T')"
# What must read exactly as it did: text that only looks like a redirection.
check_eq "#3252 control: a redirection written last is no word of the push either (#3322)" "$G|push||origin" "$(reading "$G push origin 2>&1")"
check_eq "#3252 control: a quoted message holding > is the message" "$G|commit||-m,a -> b,-m,c>d" "$(reading "$G commit -m \"a -> b\" -m 'c>d'")"
check_eq "#3252 control: a quoted name holding > is a program of that name" "" "$(reading "'$G>/dev/null' push")"
check_eq "#3252 control: an escaped > is part of the word" "" "$(reading "$G\\>x push")"
check_eq "#3252 control: arithmetic, quotes and an escape are text" 'echo,$((1<2)),a>b,a>b,c<d,>out' "$(words_of 'echo $((1<2)) "a>b" a\>b '"'c<d'"' >out')"
check_eq "#3252 control: a test compares and redirects nothing" "[[,a<b,]]" "$(words_of '[[ a<b ]]')"
check_eq "#3252 a number ending a word is the word's, and the redirection after it a word of its own" "foo2,>out,bar" "$(words_of 'foo2>out bar')"
check_eq "#3252 control: and written so it stays with its redirection" "echo,2>out" "$(words_of 'echo 2>out')"
check_eq "#3252 control: zsh's numeric range is a word" "ls,file<1-10>.txt" "$(words_of 'ls file<1-10>.txt')"
check_eq "#3252 the empty parentheses after the function keyword open no body, and the braces' first command is read" "$G|push|| ; - ; -" "$(each_tool "function f () { $G push; }; f")"
check_eq "#3252 control: a call of a function is no definition" "-" "$(each_tool 'f')"
# A string the first command of a function's body hands a shell is one nobody read before the
# header was passed over. headed_string says which commands those are, for a caller that reads such
# a string another way (the Slack drafts gate), and names no command whose string was read before.
headed(){ # headed <one command's text>: wrapper|string where only the header hid its string, else -
  python3 -B -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("sw", sys.argv[1])
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)
found = sw.headed_string(sys.argv[2])
print("|".join(found) if found else "-")' "$SW" "$1"
}
check_eq "#3252 a string handed a shell behind a function's header" "bash -c|echo hi" "$(headed 'f() { bash -c "echo hi"')"
check_eq "#3252 and behind the function keyword" "sh -c|echo hi" "$(headed 'function f { sh -c "echo hi"')"
check_eq "#3252 and where the body is the one command, as zsh takes it" "bash -c|echo hi" "$(headed 'f() bash -c "echo hi"')"
check_eq "#3252 and behind a runner inside the body" "bash -c|echo hi" "$(headed 'f() { sudo bash -c "echo hi"')"
check_eq "#3252 control: the same command with no header was always read" "-" "$(headed 'bash -c "echo hi"')"
check_eq "#3252 control: and behind a reserved word alone" "-" "$(headed '{ bash -c "echo hi"')"
check_eq "#3252 control: a header before a command that hands no string" "-" "$(headed "f() { $G push")"
check_eq "#3252 control: a header before a shell handed a file, whose commands are not in the command" "-" "$(headed 'f() { bash ./x.sh')"
check_eq "#3252 control: a function named as eval is, whose words were read before as eval's string" "-" "$(headed 'eval () { bash -c "echo hi"')"

# --- a redirection among a command's words (claude-config#3322) -----------------------------------
# The shell takes every redirection out of a command before the program gets its words, wherever it
# stands. The reader handed each on among the words (after the last one when it stood before the
# subcommand, where it stood otherwise), so a gate taking the first word that is no option for the
# endpoint of a gh api read >/dev/null, and one taking the first number for a pull request read the
# 2 of 2>/dev/null. It is taken out once now, where the words are made (tool_words). Each case is
# also read by a copy that takes none out and must read otherwise there; each control must read the
# same in both. These strings are read, never run.
python3 -B "$DIR/lib/loose-reader.py" "$DIR" "$WORK/loose-among" among
check_eq "#3322 the copy that takes no redirection out of the words was made from the reader" "0" "$?"
python3 -B "$DIR/lib/loose-reader.py" "$DIR" "$WORK/loose-marks" marks
check_eq "#3322 the copy whose shell_tokens marks no redirection was made from the reader" "0" "$?"
tool_of(){ # tool_of <reader> <command>: tool|sub|act|words, as the bash gates are handed them
  printf '%s' "$2" | python3 -B "$1" tool | tr '\035\037' '|,'
}
among(){ # among <name> <expected> <command>
  local got
  check_eq "#3322 $1" "$2" "$(tool_of "$SW" "$3")"
  got="$(tool_of "$WORK/loose-among/lib/shell-words.py" "$3")"
  if [[ "$got" != "$2" ]]; then ok; else bad "#3322 and the copy that takes none out reads it otherwise: $1 (it read '$got' too)"; fi
}
among_same(){ # among_same <name> <expected> <command>
  check_eq "#3322 control: $1" "$2" "$(tool_of "$SW" "$3")"
  check_eq "#3322 control, and the copy that takes none out reads it the same: $1" "$2" "$(tool_of "$WORK/loose-among/lib/shell-words.py" "$3")"
}
REF="repos/o/r/git/refs/heads/b"
among "gh api, glued to api" "gh|api||-X,DELETE,$REF" "gh api>/dev/null -X DELETE $REF"
among "gh api, an operator and its target after api" "gh|api||-X,DELETE,$REF" "gh api > /dev/null -X DELETE $REF"
among "gh api, between the method and the endpoint" "gh|api||-X,DELETE,$REF" "gh api -X DELETE 2>/dev/null $REF"
among "gh api, both streams after an option" "gh|api||--silent,--method,DELETE,$REF" "gh api --silent &>/dev/null --method DELETE $REF"
among "gh pr merge, before the number" "gh|pr|merge|7,--squash" "gh pr merge 2>/dev/null 7 --squash"
among "gh pr merge, a target that is a number" "gh|pr|merge|--squash,7" "gh pr merge --squash > 5 7"
among "a push, among its words" "$G|push||origin,--delete,b" "$G push origin 2>/dev/null --delete b"
among "a push, a copied descriptor before the remote" "$G|push||origin,b" "$G push 2>&1 origin b"
among "a push, a closed descriptor" "$G|push||origin,b" "$G push origin <&- b"
among "a push, a descriptor the shell names" "$G|push||origin,b" "$G push {fd}>&1 origin b"
among "a push, written last" "$G|push||origin,b" "$G push origin b 2>&1"
among "a target holding a space, quoted" "$G|push||origin" "$G push > \"a b\" origin"
among "a target made by a substitution" "$G|push||origin" "$G push >\$(mktemp -d)/x origin"
among "one written against the target of another" "$G|push||origin" "$G push >out<in origin"
among "a heredoc's opener" "$G|commit||-F,-" "$G commit -F - <<'EOF'"
among "a here string" "gh|pr|comment|5,--body-file,-" 'gh pr comment 5 --body-file - <<<"some text"'
among "an add, between its paths" "$G|add||a.txt,b.txt" "$G add a.txt > /dev/null b.txt"
among_same "a quoted message that starts with > is the message" "$G|commit||-m,> quoted,notes.txt" "$G commit -m \"> quoted\" notes.txt"
among_same "a quoted word that reads as a redirection is a word" "$G|commit||-m,x,2>odd" "$G commit -m x '2>odd'"
among_same "an escaped > is part of the word" "$G|commit||-m,x,>odd" "$G commit -m x \\>odd"
among_same "a quoted > that is an option's value" "gh|api||-H,>,-X,DELETE,$REF" "gh api -H '>' -X DELETE $REF"
among_same "a comparison inside a query is text" 'gh|api||graphql,-f,query={ a(x: ">") }' "gh api graphql -f query='{ a(x: \">\") }'"
among_same "a format holding < and > is the format" "$G|log||--format=%an <%ae>,-1" "$G log --format='%an <%ae>' -1"
among_same "a command with no redirection" "$G|push||origin,main" "$G push origin main"
# What was taken out is given beside the text, as written, for a reader that wants it.
check_eq "#3322 unredirected gives the text without them and the redirections it took" "$G push origin main|2>&1,>'a b',<<<x" "$(python3 -B -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("sw", sys.argv[1])
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)
text, taken = sw.unredirected(sys.argv[2])
print(" ".join(text.split()) + "|" + ",".join(taken))' "$SW" "$G push 2>&1 origin >'a b' main <<<x")"
# The command's own words keep every redirection, for a reader that judges where output goes
# (lib/push-scope.sh ps__writes_out reads these, never the tool's words).
check_eq "#3322 control: the command's own words still hold the redirection" "$G,push,>,out.txt,origin" "$(words_of "$G push > out.txt origin")"
check_eq "#3322 control: and so does the copy that takes none out of the tool's words" "$G,push,>,out.txt,origin" "$(printf '%s' "$G push > out.txt origin" | python3 -B "$WORK/loose-among/lib/shell-words.py" words | tr '\037' ',')"

# The words a caller cut itself with shell_tokens (gh_issue_scan.py, lib/merge-selector.py): an
# operator written outside quotes is marked, and tool_command takes it out with its target. Each
# case is also read by a copy whose shell_tokens marks none, and must read otherwise there.
toks_of(){ # toks_of <reader> <tokens|split> <command>: sub|act|words as tool_command reads them
  python3 -B -c '
import importlib.util, shlex, sys
spec = importlib.util.spec_from_file_location("sw", sys.argv[1])
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)
words = shlex.split(sys.argv[3]) if sys.argv[2] == "split" else sw.shell_tokens(sys.argv[3])
found = sw.tool_command(words)
print("|".join(found[1:3]) + "|" + ",".join(found[3] + found[4]) if found else "")' "$1" "$2" "$3"
}
marked(){ # marked <name> <expected> <command>
  local got
  check_eq "#3322 tokens: $1" "$2" "$(toks_of "$SW" tokens "$3")"
  got="$(toks_of "$WORK/loose-marks/lib/shell-words.py" tokens "$3")"
  if [[ "$got" != "$2" ]]; then ok; else bad "#3322 and the copy that marks none reads it otherwise: $1 (it read '$got' too)"; fi
}
marked_same(){ # marked_same <name> <expected> <tokens|split> <command>
  check_eq "#3322 control: $1" "$2" "$(toks_of "$SW" "$3" "$4")"
  check_eq "#3322 control, and the copy that marks none reads it the same: $1" "$2" "$(toks_of "$WORK/loose-marks/lib/shell-words.py" "$3" "$4")"
}
marked "a merge, a redirection before the number" "pr|merge|7" "gh pr merge 2>/dev/null 7"
marked "a merge, a target that is a number" "pr|merge|--squash,7" "gh pr merge --squash > 5 7"
marked "a merge, a copied descriptor written last" "pr|merge|7" "gh pr merge 7 2>&1"
marked "a merge through the API, after api" "api||-X,PUT,repos/o/x/pulls/7/merge" "gh api > /dev/null -X PUT repos/o/x/pulls/7/merge"
marked "a create, a here string after its flags" "issue|create|--title,T,--body-file,-" "gh issue create --title T --body-file - <<< text"
marked_same "tokens: a quoted > that is a flag's value stays, with the word after it" "pr|merge|--body,>,7" tokens "gh pr merge --body '>' 7"
marked_same "tokens: a quoted 2> is a word" "pr|merge|2>,7" tokens "gh pr merge '2>' 7"
marked_same "tokens: an escaped > is a word" "pr|merge|>,7" tokens "gh pr merge \\> 7"
marked_same "tokens: a quoted digit against an operator is not marked" "pr|merge|2>,x,7" tokens "gh pr merge \"2\">x 7"
marked_same "split: a word a caller split itself is never marked, so it stays" "pr|merge|2>/dev/null,7" split "gh pr merge 2>/dev/null 7"
check_eq "#3322 control: shell_tokens cuts the same tokens as before, marked or not" "gh,pr,merge,2>,/dev/null,7,>,x" "$(words_read "$SW" cut "gh pr merge 2>/dev/null 7 '>' x")"
check_eq "#3322 control: a # starts no comment unless the caller asks, and a broken quote still raises" "a,#b|ValueError|a|a,b" "$(python3 -B -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("sw", sys.argv[1])
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)
out = [",".join(sw.shell_tokens("a #b"))]
try:
    sw.shell_tokens("a \"b")
    out.append("read")
except ValueError:
    out.append("ValueError")
out.append(",".join(sw.shell_tokens("a #b", commenters="#")))
out.append(",".join(sw.shell_tokens("a b \"c", commenters="#", partial=True)))
print("|".join(out))' "$SW")"

# --- a compiled program is no script file (claude-config#3299) -------------------------------------
# A caller that asks for the script files a command runs (every_command with a list) was handed the
# bytes of a compiled program run by its path as commands: 616 of them for one Mach-O helper, measured
# 2026-11-19. The kernel runs such a file, or the shell refuses it; no shell reads it as commands. The
# reader now leaves it unread and says so (compiled_program), for a file run by its path or handed to
# bash whose first four bytes are a Mach-O or ELF magic number with a NUL byte after them before
# anything a shell ends a word at. Every other file is read exactly as before, because a shell does
# run it (measured 2026-11-21 on zsh 5.9, bash 3.2, dash and ksh): one with a NUL after its first
# line, one with bytes that are not UTF-8, one with the magic number and no NUL, and any file handed
# to zsh, sh, dash or ksh or sourced. The fixtures are a few bytes written here, never committed.
# Every case is also read by a copy of the reader that calls nothing compiled, and must read
# otherwise there; a control reads the same in both.
C3299="$WORK/c3299"; mkdir -p "$C3299"
python3 -B "$DIR/lib/loose-reader.py" "$DIR" "$WORK/loose-compiled" compiled
check_eq "#3299 the copy that calls nothing compiled was made from the reader" "0" "$?"
printf '\317\372\355\376\014\000\000\001\000\000\000\000\ngit push origin main\n' > "$C3299/tool"
printf '\177ELF\002\001\001\000\000\000\000\000\ngit push origin main\n' > "$C3299/elftool"
printf '\312\376\272\276\000\000\000\002\ngit push origin main\n' > "$C3299/fattool"
{ printf '\317\372\355\376\014\000\000\001'; head -c 300000 /dev/zero; } > "$C3299/bigtool"
printf '#!/bin/bash\ngit push origin main\n\000\000\n' > "$C3299/nul-later.sh"
printf 'git push origin main # caf\351\n' > "$C3299/latin1.sh"
printf '\177ELF;git push origin main\n' > "$C3299/magic-no-nul"
printf '\177ELF;git push origin main;\000\n' > "$C3299/magic-break-nul"
printf '#!/bin/bash\ngit push origin main\n' > "$C3299/plain.sh"
printf '#!/usr/bin/env python3\nimport os\nos.system("git push origin main")\n' > "$C3299/tool.py"
script_read(){ # script_read <reader> <command>: each command as depth:text, the script files read, the programs called compiled
  python3 -B -c '
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("sw", sys.argv[1])
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)
scripts, out, compiled = [], [], []
for d, text, wrapper, why, depth in sw.every_command(sys.argv[3], sys.argv[2], scripts):
    out.append("%d:%s" % (depth, text.strip() if text.isprintable() else "(bytes)"))
    name = sw.script_file(why) if why else None
    if name and sw.compiled_program(name, d, wrapper):
        compiled.append(os.path.basename(name))
print("%s | read %d | compiled %s" % (" ; ".join(out), len(scripts), ",".join(compiled) or "-"))' "$1" "$C3299" "$2" 2>&1
}
compiled(){ # compiled <name> <expected> <command>
  local loose
  check_eq "#3299 $1" "$2" "$(script_read "$SW" "$3")"
  loose="$(script_read "$WORK/loose-compiled/lib/shell-words.py" "$3")"
  if [[ "$loose" != "$2" ]]; then ok; else bad "#3299 and the copy that calls nothing compiled reads it otherwise: $1 (it read '$loose' too)"; fi
}
compiled_same(){ # compiled_same <name> <expected> <command>
  check_eq "#3299 control: $1" "$2" "$(script_read "$SW" "$3")"
  check_eq "#3299 control, and the copy that calls nothing compiled reads it the same: $1" "$2" "$(script_read "$WORK/loose-compiled/lib/shell-words.py" "$3")"
}
compiled "a Mach-O program run by its path is not read as a script" "0:./tool --front-window notes.txt | read 0 | compiled tool" "./tool --front-window notes.txt"
compiled "nor an ELF program" "0:./elftool | read 0 | compiled elftool" "./elftool"
compiled "nor a universal Mach-O program" "0:./fattool | read 0 | compiled fattool" "./fattool"
compiled "nor one named by its full path" "0:$C3299/tool | read 0 | compiled tool" "$C3299/tool"
compiled "nor one handed to bash, which refuses to run it" "0:bash tool | read 0 | compiled tool" "bash tool"
compiled "the commands beside it are still read" "0:./tool ; 0:git push origin main | read 0 | compiled tool" "./tool && git push origin main"
compiled "a program too large to read as a script is still called compiled" "0:./bigtool | read 0 | compiled bigtool" "./bigtool"
compiled_same "a script with a NUL after its first line still runs, so it is still read" "0:./nul-later.sh ; 1:git push origin main ; 1:(bytes) | read 1 | compiled -" "./nul-later.sh"
compiled_same "a script with bytes that are not UTF-8 still runs, so it is still read" "0:./latin1.sh ; 1:git push origin main | read 1 | compiled -" "./latin1.sh"
compiled_same "the magic number with no NUL after it is run as commands by a shell, so it is still read" "0:./magic-no-nul ; 1:(bytes) ; 1:git push origin main | read 1 | compiled -" "./magic-no-nul"
compiled_same "and so is one whose NUL comes after a word has ended, which ksh runs" "0:./magic-break-nul ; 1:(bytes) ; 1:git push origin main ; 1:(bytes) | read 1 | compiled -" "./magic-break-nul"
for shell in zsh sh dash ksh; do
  compiled_same "$shell runs the lines of any file it is handed, so it is still read" "0:$shell tool ; 1:(bytes) ; 1:git push origin main | read 1 | compiled -" "$shell tool"
done
compiled_same "a sourced file is run by the shell itself, so it is still read" "0:source tool ; 1:(bytes) ; 1:git push origin main | read 1 | compiled -" "source tool"
compiled_same "and by the dot spelling" "0:. ./tool ; 1:(bytes) ; 1:git push origin main | read 1 | compiled -" ". ./tool"
compiled_same "a shell script is read as it was" "0:./plain.sh ; 1:git push origin main | read 1 | compiled -" "./plain.sh"
compiled_same "a script whose #! names python, run by its path, was never read as a shell script" "0:./tool.py | read 0 | compiled -" "./tool.py"
compiled_same "handed to bash, bash runs its lines as commands, so it is read as one" "0:bash tool.py ; 1:import os ; 1:os.system(\"git push origin main\") | read 1 | compiled -" "bash tool.py"
compiled_same "a file that is not there is no compiled program" "0:./missing | read 0 | compiled -" "./missing"

mkdir -p "$WORK/empty"
scan "$WORK/empty"
check_eq "a folder with no hook is refused, not passed" "2" "$rc"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
