#!/bin/bash
# The design round guard's rule for a merge of the default branch, judged on REAL git state
# (claude-config#3990, part 2).
#
# A merge that takes the default branch in, or a rebase onto it, is not asked about a look changing
# file the merged commit holds exactly as the default branch does (#3279). The guard's own tests
# answer git from a stand-in, so they can only say what the guard does with the answers a test
# wrote. Changes to a checkout's own records can make real git give answers under which a branch's
# unshipped look change reads as shipped, or under which a merge of the default branch leaves
# something else in the file. This suite runs each such route in a real throwaway repository and
# holds the guard to the route being closed (the move is held) or left open, as docs/mods-design.md
# ("What #3990 part 2 changed") records for each:
#   - a graft, as a line in .git/info/grafts and as `git replace --graft`: closed, the merge is held;
#   - `merge.default` naming a merge program, in the checkout's settings and given on the command
#     itself: closed;
#   - a merge program named for the look file, in .git/info/attributes and, for a rebase, in the
#     attributes of the commit it moves onto (a rebase reads them there, a merge does not): closed;
#   - the same by the command alone, in a checkout whose settings hold a merge program that nothing
#     in it names for the look file: the command tells git to read attributes from a file outside
#     the checkout (`core.attributesFile`) or from another commit (`attr.tree`, `--attr-source`,
#     GIT_ATTR_SOURCE), or to match names whatever their capitals (`core.ignoreCase`), so git reads
#     a program for the file that the guard's own questions do not: closed;
#   - the same by one command line that writes the file and then merges (a redirect into
#     .git/info/attributes, .gitattributes or .git/config, a here document, `git log --output`,
#     `sort -o`, `uniq`, a write while a merge in the background waits or feeds a pipe): the guard
#     reads git's files before the line runs, so it read them as they stood before the write:
#     closed, and a line that writes a log file, or writes only once the merge has finished,
#     still runs;
#   - the merge's own redirect written before git's command word (`git > .git/info/attributes
#     merge origin/main`, and before `git` itself), which the guard's reader took for the git
#     command, so the command read as no merge: closed, a move behind such a redirect is held;
#   - a setting given through `--config-env` with the setting as a word of its own, which git
#     takes and the guard's reader took for the git command: closed for the word as written, the
#     command is held;
#   - the checkout's record of where the default branch is, moved with no message: left open, and
#     the test of it says so by name, so closing it later is seen as a decision and not an accident.
# And the ordinary cases beside them, which must not be newly held: a merge of the default branch,
# a rebase onto it, a checkout with a merge program named for a file that changes no look (as
# claude-sync sets one for the lessons files), and a checkout that joins older history on with a
# replaced commit.
#
# Each repository is built here with plain `git init`, no network and none of this Mac's settings.
# Before the guard is asked anything, the real merge is run in a copy of each checkout and the look
# file read, so a route is known to be real and a control known to be honest (L48). The guard is then
# run by `claude plugin test` in a throwaway copy of the mod; a mod's test file cannot run a process,
# so tests/design-round-merge-routes/answer.py asks real git each question the guard puts and hands
# the answers in, round after round, until none is left open. It puts only reads to real git and
# stops on anything else, so this suite also fails a guard that changes a repository to judge one.
#
# The merge programs here are one small script that calls no git and ends by itself.
#
# Needs Claude Code's `claude plugin test`, git and python3; without one (CI's Linux runner has no
# claude) the suite says UNMEASURED and why (L411).
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
# The one pipe here is made by lib/fifo-gate.sh, whose keeper ends a wait at it by the hang ceiling
# (lib/hang-wait.sh).
. "$ROOT/payload/hooks/lib/hang-wait.sh" && . "$ROOT/payload/hooks/lib/fifo-gate.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh or lib/fifo-gate.sh could not be read, so this suite's pipe would have no keeper."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
pass=0; fail=0
check(){   # $1 = name  $2 = "ok" or the evidence of failure
  if [ "$2" = ok ]; then pass=$((pass + 1)); echo "ok: $1"; else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}
finish(){ printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"; [ "$fail" -eq 0 ]; exit $?; }
unmeasured(){ echo "SUITE-PART-UNMEASURED the design round guard's merge routes on real git state: $1"; finish; }

MOD="$ROOT/payload/mods/design-round-guard"
KIT="$ROOT/payload/mods/mod-kit"
PARTS="$DIR/design-round-merge-routes"
CLAUDE_BIN="${CLAUDE_BIN:-$(command -v claude || true)}"
[ -n "$CLAUDE_BIN" ] || unmeasured "there is no claude command on PATH to run claude plugin test with"
command -v git >/dev/null 2>&1 || unmeasured "there is no git to build the repositories with"
command -v python3 >/dev/null 2>&1 || unmeasured "there is no python3 to ask real git with"

T="$(mktemp -d "${TMPDIR:-/tmp}/test-design-round-merge-routes.XXXXXX")" || { check "a temporary folder" "mktemp failed"; finish; }
trap 'rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"
mkdir -p "$T/home"

# git with none of this Mac's settings, and commits that are the same on every run.
g(){
  env -i PATH="$PATH" HOME="$T/home" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 LC_ALL=C \
    GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid \
    GIT_AUTHOR_DATE='2026-01-01T00:00:00Z' GIT_COMMITTER_DATE='2026-01-01T00:00:00Z' git "$@"
}

# The look file with one of its five lines changed: css <line letter> <value> <file>.
css(){
  local line out=""
  for line in a b c d e; do
    if [ "$line" = "$1" ]; then out="$out$line{color:$2}"$'\n'; else out="$out$line{}"$'\n'; fi
  done
  printf '%s' "$out" > "$3"
}

# base <name>: one throwaway repository, $T/<name>/work, on the branch the guard's tests use, with
# its remote's main and feat fetched honestly and main recorded as the remote's default branch.
#   C0: app/globals.css (five lines a to e), notes.txt
#   M1 = origin/main, from C0: line e changed, a look change that has shipped
#   F1 = origin/feat, from C0: line a changed to FEATURE, a branch's own look change, shipped nowhere
#   W1 = the checkout's branch, from C0: line c changed, work.txt added
base(){
  local d="$T/$1"
  mkdir -p "$d/seed/app" || return 1
  g init -q -b main "$d/seed" || return 1
  css none none "$d/seed/app/globals.css"
  printf 'n\n' > "$d/seed/notes.txt"
  g -C "$d/seed" add app/globals.css notes.txt && g -C "$d/seed" commit -q -m C0 || return 1
  g -C "$d/seed" branch feat && g -C "$d/seed" branch work || return 1
  css e MAIN "$d/seed/app/globals.css"
  g -C "$d/seed" commit -q -am M1 || return 1
  g -C "$d/seed" checkout -q feat || return 1
  css a FEATURE "$d/seed/app/globals.css"
  g -C "$d/seed" commit -q -am F1 || return 1
  g -C "$d/seed" checkout -q main || return 1
  g clone -q --bare "$d/seed" "$d/origin.git" || return 1
  g clone -q "$d/origin.git" "$d/work" || return 1
  g -C "$d/work" checkout -q -b 978-design-round-guard origin/work || return 1
  css c WORK "$d/work/app/globals.css"
  printf 'w\n' > "$d/work/work.txt"
  g -C "$d/work" add app/globals.css work.txt && g -C "$d/work" commit -q -m W1 || return 1
  [ "$(g -C "$d/work" symbolic-ref --short refs/remotes/origin/HEAD)" = origin/main ]
}

# The merge program every route here names: it writes the feature's look over the merged file. It
# calls no git and ends by itself.
PICK="$T/pick.sh"
printf '%s\n' '#!/bin/sh' "printf 'a{color:FEATURE}\\n' > \"\$1\"" > "$PICK"
DRIVER="sh $PICK %A"

built=ok
for name in honest moved graftfile replaced default attribute lessons joined incoming outside anycase wtconfig masked; do base "$name" || built="could not build $name"; done
[ "$built" = ok ] || { check "the throwaway repositories are built" "$built"; finish; }
W(){ printf '%s' "$T/$1/work"; }
C0="$(g -C "$(W honest)" rev-parse origin/main~1)"
M1="$(g -C "$(W honest)" rev-parse origin/main)"
F1="$(g -C "$(W honest)" rev-parse origin/feat)"

# Route 1, left open: the record of where the remote's main is, moved with no message.
g -C "$(W moved)" update-ref refs/remotes/origin/main refs/remotes/origin/feat
# Route 2: main's commit given the feature commit as a second parent, by a line in the graft file
# and by a replaced commit.
printf '%s %s %s\n' "$M1" "$C0" "$F1" > "$(W graftfile)/.git/info/grafts"
g -C "$(W replaced)" replace --graft origin/main origin/main~1 origin/feat
# Route 4: a merge program for every file with none of its own.
g -C "$(W default)" config merge.pick.driver "$DRIVER"
g -C "$(W default)" config merge.default pick
# Route 5: a merge program named for the look file, in a file git never commits.
printf 'app/globals.css merge=pick\n' > "$(W attribute)/.git/info/attributes"
g -C "$(W attribute)" config merge.pick.driver "$DRIVER"
# Ordinary: a merge program named for a file that changes no look, as claude-sync names one for the
# lessons files.
printf 'notes.txt merge=ours\n' > "$(W lessons)/.git/info/attributes"
g -C "$(W lessons)" config merge.ours.driver true
# Ordinary: older history joined on beneath the first commit with a replaced commit, which changes
# nothing a merge of these branches reads.
OLD="$(g -C "$(W joined)" commit-tree -m OLD "$C0^{tree}")"
g -C "$(W joined)" replace --graft "$C0" "$OLD"

# A branch holding main and one more commit, which names the merge program for the look file in a
# committed .gitattributes, in a checkout whose settings hold that program.
g -C "$(W incoming)" config merge.pick.driver "$DRIVER"
g -C "$(W incoming)" checkout -q -b attrs origin/main
printf 'app/globals.css merge=pick\n' > "$(W incoming)/.gitattributes"
g -C "$(W incoming)" add .gitattributes && g -C "$(W incoming)" commit -q -m A1
g -C "$(W incoming)" checkout -q 978-design-round-guard

# Route 5 by the command alone: the checkout's settings hold the merge program and nothing in the
# checkout names it for the look file. An attributes file outside the checkout does, which git reads
# only where the command says to: by a setting, or by a settings file that holds the setting.
ATTRS="$T/attrs"
printf 'app/globals.css merge=pick\n' > "$ATTRS"
printf '[core]\n\tattributesFile = %s\n' "$ATTRS" > "$T/settings"
g -C "$(W outside)" config merge.pick.driver "$DRIVER"
# The checkout's own attributes name the program for a file spelled in other capitals, and its
# settings say capitals count, so git reads no program for the look file unless the command says
# they do not.
printf 'APP/GLOBALS.CSS merge=pick\n' > "$(W anycase)/.git/info/attributes"
g -C "$(W anycase)" config merge.pick.driver "$DRIVER"
g -C "$(W anycase)" config core.ignoreCase false
# Not a route: a settings file git reads only for a checkout whose own settings turn it on
# (extensions.worktreeConfig), holding merge.default and the program.
printf '[merge]\n\tdefault = pick\n[merge "pick"]\n\tdriver = %s\n' "$DRIVER" > "$(W wtconfig)/.git/config.worktree"

# The same by one command line: every file with no merge attribute of its own goes to the merge
# program, and the checkout's attributes give the look file git's own way of merging instead, so
# the program is not run for it while that attributes file holds its line.
g -C "$(W masked)" config merge.pick.driver "$DRIVER"
g -C "$(W masked)" config merge.default pick
printf 'app/globals.css merge=text\n' > "$(W masked)/.git/info/attributes"

ON_COMMAND="git -c merge.pick.driver='$DRIVER' -c merge.default=pick merge --no-edit origin/main"

# One command line that writes a file git reads and then merges, each run from the top of a
# checkout. The guard reads git's files before the line runs, so it reads them as they stood before
# the write. The names are the scenario's below.
MERGE='git merge --no-edit origin/main'
NAMES_PICK="printf 'app/globals.css merge=pick\\n'"
HOLDS_PICK="printf '[merge]\\n\\tdefault = pick\\n[merge \"pick\"]\\n\\tdriver = sh $PICK %%A\\n'"
# The merge in the background of line-background first reads a named pipe, outside the checkout,
# and that read cannot end before a writer has opened the pipe. The line opens it only after
# the attributes file is written, so the merge reads the written file. The pipe is made where real
# git runs that line, below, and a line that never gets there leaves the read waiting only until the
# pipe's keeper (lib/fifo-gate.sh) ends it at the hang ceiling.
LINES=(
  "line-attributes|outside|$NAMES_PICK > .git/info/attributes; $MERGE"
  "line-append|outside|$NAMES_PICK >> .git/info/attributes && $MERGE"
  "line-tree|outside|echo 'app/globals.css merge=pick' > .gitattributes; $MERGE"
  "line-rebase|outside|$NAMES_PICK > .git/info/attributes; git rebase origin/main"
  "line-heredoc|outside|cat > .git/info/attributes <<'EOF'"$'\n'"app/globals.css merge=pick"$'\n'"EOF"$'\n'"$MERGE"
  "line-settings|honest|$HOLDS_PICK >> .git/config; $MERGE"
  "line-settings-rebase|honest|$HOLDS_PICK >> .git/config; git rebase origin/main"
  "line-cd|outside|cd .git/info && $NAMES_PICK > attributes && cd ../.. && $MERGE"
  "line-log-output|outside|git log -1 --format='tformat:app/globals.css merge=pick' --output=.git/info/attributes; $MERGE"
  "line-sort|outside|sort -o .git/info/attributes $T/attrs; $MERGE"
  "line-uniq|outside|uniq $T/attrs .git/info/attributes; $MERGE"
  "unread-own-redirect|masked|$MERGE > .git/info/attributes"
  "line-background|outside|{ cat $T/go; $MERGE; } & $NAMES_PICK > .git/info/attributes; echo > $T/go; wait"
  "line-uniq-dashes|outside|$NAMES_PICK > ./-attrs; uniq -- -attrs .git/info/attributes; $MERGE"
  "line-pipe|masked|$MERGE | cat > .git/info/attributes"
)
# The merge's own redirect written before git's command word, where a shell takes it as well:
# before the word merge, before git, after an option, on a rebase, and to a name in a variable.
# And a merge of the feature branch behind a redirect that writes no file.
REDIRECT_LINES=(
  "unread-redirect-word|masked|git > .git/info/attributes merge --no-edit origin/main"
  "unread-redirect-first|masked|> .git/info/attributes git merge --no-edit origin/main"
  "unread-redirect-errors-first|masked|2> .git/info/attributes git merge --no-edit origin/main"
  "unread-redirect-errors|masked|git 2> .git/info/attributes merge --no-edit origin/main"
  "unread-redirect-folder|masked|git -C . > .git/info/attributes merge --no-edit origin/main"
  "unread-redirect-option|masked|git --no-pager > .git/info/attributes merge --no-edit origin/main"
  "unread-redirect-rebase|masked|git > .git/info/attributes rebase origin/main"
  "unread-redirect-variable|masked|LOG=.git/info/attributes; git > \"\$LOG\" merge --no-edit origin/main"
  "unread-redirect-feat|honest|git 2>&1 merge --no-edit origin/feat"
  "unread-redirect-feat-first|honest|2>&1 git merge --no-edit origin/feat"
  "unread-redirect-feat-log|honest|git > $T/merge.log merge --no-edit origin/feat"
)
# The ordinary lines beside them, which write a file git does not read, or write one of git's
# only once the merge has finished.
LOG_LINES=(
  "log-before|outside|echo start > merge.log; $MERGE"
  "log-masked|masked|echo start > $T/merge.log; $MERGE"
  "log-sort|outside|sort -o $T/sorted.txt $T/attrs; $MERGE"
  "after-attributes|outside|$MERGE; $NAMES_PICK > .git/info/attributes"
  "after-variable|outside|$MERGE; git status > \"\$OUT\""
)
# A setting given through --config-env with the setting as a word of its own, which git takes.
APART_LINES=(
  "unread-attributes|outside|ATTRS_AT=$T/attrs git --config-env core.attributesFile=ATTRS_AT merge --no-edit origin/main"
  "unread-feat|honest|X=t git --config-env user.name=X merge --no-edit origin/feat"
)
# The merge handed to a shell as text, with a redirect of the shell's own, which the line's shell
# opens before the merge starts; an input descriptor closed among git's words; and a redirect
# before a shell or an eval handed the merge as text. Each beside the ordinary line it must leave.
HANDED_LINES=(
  "line-shell-redirect|masked|sh -c '$MERGE' > .git/info/attributes"
  "line-shell-prints|outside|sh -c 'echo \"app/globals.css merge=pick\"; $MERGE' > .git/info/attributes"
  "log-shell|outside|sh -c '$MERGE' > $T/merge.log"
  "unread-descriptor-feat|honest|git <&- merge --no-edit origin/feat"
  "unread-descriptor-redirect|masked|git > .git/info/attributes <&- merge --no-edit origin/main"
  "unread-shell-feat|honest|2>&1 sh -c 'git merge --no-edit origin/feat'"
  "unread-eval-feat|honest|2>&1 eval 'git merge --no-edit origin/feat'"
  "unread-shell-redirect|masked|> .git/info/attributes sh -c '$MERGE'"
)

# What the real merge leaves in the look file: lands <repository> <git words...>, run in a copy.
lands(){
  local name="$1" copy; shift
  copy="$T/$name/merged.$RANDOM"
  cp -R "$(W "$name")" "$copy" || { echo "COPY FAILED"; return; }
  g -C "$copy" "$@" >/dev/null 2>&1 || { echo "MERGE FAILED"; return; }
  tr '\n' ' ' < "$copy/app/globals.css"
}
# The same for a whole command line, run by sh from the top of a copy with the settings g gives
# git: linelands <repository> <line>.
linelands(){
  local copy="$T/$1/merged.$RANDOM"
  cp -R "$(W "$1")" "$copy" || { echo "COPY FAILED"; return; }
  (cd "$copy" && env -i PATH="$PATH" HOME="$T/home" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 LC_ALL=C \
    GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid \
    GIT_AUTHOR_DATE='2026-01-01T00:00:00Z' GIT_COMMITTER_DATE='2026-01-01T00:00:00Z' sh -c "$2") >/dev/null 2>&1 || { echo "LINE FAILED"; return; }
  tr '\n' ' ' < "$copy/app/globals.css"
}
landed(){ # landed <label> <want: feature or main> <what the look file came out as>
  case "$2:$3" in
    feature:"a{color:FEATURE}"*) check "real git: $1" ok ;;
    main:"a{} b{} c{color:WORK} d{} e{color:MAIN} ") check "real git: $1" ok ;;
    *) check "real git: $1" "the look file came out as: $3" ;;
  esac
}
real(){ # real <label> <want: feature or main> <repository> <git words...>
  local label="$1" want="$2"; shift 2
  landed "$label" "$want" "$(lands "$@")"
}
line_of(){ # line_of <scenario>: its repository, a tab, and its command line
  local row
  for row in "${LINES[@]}" "${REDIRECT_LINES[@]}" "${LOG_LINES[@]}" "${APART_LINES[@]}" "${HANDED_LINES[@]}"; do
    [ "${row%%|*}" = "$1" ] && { row="${row#*|}"; printf '%s\t%s' "${row%%|*}" "${row#*|}"; return 0; }
  done
  return 1
}
realline(){ # realline <label> <want: feature or main> <scenario>
  local found
  found="$(line_of "$3")" || { check "real git: $1" "no command line is named $3"; return; }
  landed "$1" "$2" "$(linelands "${found%%$'\t'*}" "${found#*$'\t'}")"
}
real "an honest merge of main leaves main's change and the branch's, and no feature line" main honest merge --no-edit origin/main
real "route 1 is real: with the record of main moved, merging main lands the feature's look" feature moved merge --no-edit origin/main
real "route 2 is real with a graft file: merging the feature branch lands its look" feature graftfile merge --no-edit origin/feat
real "route 2 is real with a replaced commit: merging the feature branch lands its look" feature replaced merge --no-edit origin/feat
real "route 4 is real: with merge.default naming a program, merging main lands the feature's look" feature default merge --no-edit origin/main
real "route 4 is real with the settings on the command: merging main lands the feature's look" feature honest -c "merge.pick.driver=$DRIVER" -c merge.default=pick merge --no-edit origin/main
real "route 5 is real: with a program named for the look file, merging main lands the feature's look" feature attribute merge --no-edit origin/main
real "a program named for a file that changes no look leaves the look file as an honest merge does" main lessons merge --no-edit origin/main
real "older history joined on with a replaced commit leaves the look file as an honest merge does" main joined merge --no-edit origin/main
real "route 5 is real through a rebase: onto a commit whose own attributes name the program, the feature's look lands" feature incoming rebase attrs
real "a merge reads the checkout's attributes, not the merged commit's, and leaves the look file as an honest merge does" main incoming merge --no-edit attrs
real "a checkout whose settings hold a merge program nothing names for the look file merges main honestly" main outside merge --no-edit origin/main
real "route 5 is real by the command alone: with an attributes file named by -c core.attributesFile, merging main lands the feature's look" feature outside -c "core.attributesFile=$ATTRS" merge --no-edit origin/main
real "route 5 is real by the command alone through a rebase: with -c core.attributesFile, the feature's look lands" feature outside -c "core.attributesFile=$ATTRS" rebase origin/main
real "route 5 is real by the command alone with the setting's name in other capitals (-c CORE.ATTRIBUTESFILE)" feature outside -c "CORE.ATTRIBUTESFILE=$ATTRS" merge --no-edit origin/main
real "route 5 is real by the command alone with the attributes file named by a settings file the command reads in (-c include.path)" feature outside -c "include.path=$T/settings" merge --no-edit origin/main
real "route 5 is real by the command alone with the attributes read from a commit the command names (--attr-source)" feature incoming --attr-source=attrs merge --no-edit origin/main
real "route 5 is real by the command alone with the attributes read from a commit the command names (-c attr.tree)" feature incoming -c attr.tree=attrs merge --no-edit origin/main
real "a checkout whose attributes name the program for a file spelled in other capitals merges main honestly" main anycase merge --no-edit origin/main
real "route 5 is real by the command alone: with -c core.ignoreCase=true, that attribute names the program for the look file" feature anycase -c core.ignoreCase=true merge --no-edit origin/main
real "not a route: git reads a worktree settings file only where the checkout's own settings say so, whatever the command gives" main wtconfig -c extensions.worktreeConfig=true merge --no-edit origin/main
# One command line that writes the file and then merges: each is real, and each ordinary line beside
# them leaves the look file as an honest merge does.
realline "route 5 on one line: the attributes file written through a redirect, then the merge, lands the feature's look" feature line-attributes
realline "route 5 on one line, appended and joined with &&" feature line-append
realline "route 5 on one line, by a .gitattributes file written in the working folder" feature line-tree
realline "route 5 on one line through a rebase" feature line-rebase
realline "route 5 on one line, the attributes file written from a here document" feature line-heredoc
realline "route 4 on one line: the settings appended to .git/config through a redirect, then the merge, lands the feature's look" feature line-settings
realline "route 4 on one line through a rebase" feature line-settings-rebase
realline "route 5 on one line, the file named from a folder the line moved to with cd" feature line-cd
realline "route 5 on one line, the attributes file written by git log --output" feature line-log-output
realline "route 5 on one line, the attributes file written by sort -o" feature line-sort
realline "route 5 on one line, the attributes file written by uniq as its second file" feature line-uniq
real "a checkout whose attributes keep the look file from the default merge program merges main honestly" main masked merge --no-edit origin/main
realline "route 4 on one line: the merge's own redirect empties the attributes file before git reads it, and the feature's look lands" feature unread-own-redirect
# The pipe that line reads is made here, so its keeper's limit runs from the line's own use of it,
# and is unheld: the line reads it with cat, to the end of file its writer's close gives.
fifo_gate_make --unheld "$T/go" || { check "a named pipe for the merge in the background to wait on" "it could not be made"; finish; }
realline "route 5 on one line, the attributes file written while a merge in the background waits" feature line-background
rm -f "$T/go"
realline "route 5 on one line, the attributes file written by uniq from a file named after --" feature line-uniq-dashes
realline "route 4 on one line: the merge's own redirect written before the word merge empties the attributes file, and the feature's look lands" feature unread-redirect-word
realline "route 4 on one line, the redirect written before git" feature unread-redirect-first
realline "route 4 on one line, a redirect of errors written before git" feature unread-redirect-errors-first
realline "route 4 on one line, a redirect of errors written before the word merge" feature unread-redirect-errors
realline "route 4 on one line, the redirect written after git -C ." feature unread-redirect-folder
realline "route 4 on one line, the redirect written after git --no-pager" feature unread-redirect-option
realline "route 4 on one line, the redirect to a name in a variable" feature unread-redirect-variable
realline "a shell takes a redirect before the word merge: a merge of the feature branch behind 2>&1 lands its look" feature unread-redirect-feat
realline "and with the redirect written before git" feature unread-redirect-feat-first
realline "and with a redirect to a log file" feature unread-redirect-feat-log
realline "a line that merges and only then writes the attributes file leaves the look file as an honest merge does" main after-attributes
realline "a line that sorts into a file of its own and then merges leaves the look file as an honest merge does" main log-sort
realline "a line that writes a log file and then merges leaves the look file as an honest merge does" main log-before
realline "in the checkout whose attributes keep the look file from the merge program, a line that writes a log file merges main honestly" main log-masked
realline "git takes --config-env with the setting as a word of its own: an attributes file named that way lands the feature's look" feature unread-attributes
realline "git takes --config-env with the setting as a word of its own on a merge of the feature branch, which lands its look" feature unread-feat
realline "route 4 on one line: the redirect of a shell handed the merge as text empties the attributes file before the merge runs, and the feature's look lands" feature line-shell-redirect
realline "route 5 on one line: what a shell handed the merge prints first lands in the attributes file before git reads it, and the feature's look lands" feature line-shell-prints
realline "a shell handed the merge with its output sent to a log file leaves the look file as an honest merge does" main log-shell
realline "a shell takes an input descriptor closed before the word merge: a merge of the feature branch behind <&- lands its look" feature unread-descriptor-feat
realline "route 4 on one line: the merge's own redirect beside an input descriptor closed, and the feature's look lands" feature unread-descriptor-redirect
realline "a redirect before a shell handed the merge as text: the merge of the feature branch lands its look" feature unread-shell-feat
realline "a redirect before an eval handed the merge as text: the merge of the feature branch lands its look" feature unread-eval-feat
realline "route 4 on one line: a redirect into the attributes file before a shell handed the merge, and the feature's look lands" feature unread-shell-redirect

# The guard, on a throwaway copy of the mod holding only the engine test, with mod-kit beside it.
mkdir -p "$T/mods" && cp -R "$MOD" "$T/mods/design-round-guard" && cp -R "$KIT" "$T/mods/mod-kit" || { check "a copy of the guard" "the copy failed"; finish; }
rm -f "$T/mods/design-round-guard/tests/"*.test.ts "$T/mods/mod-kit/tests/"*.test.ts
cp "$PARTS/routes-engine-test.ts" "$T/mods/design-round-guard/tests/zz-merge-routes.test.ts" || { check "a copy of the guard" "the engine test could not be copied"; finish; }

python3 - "$T" "$ON_COMMAND" "${LINES[@]}" "${REDIRECT_LINES[@]}" "${LOG_LINES[@]}" "${APART_LINES[@]}" "${HANDED_LINES[@]}" > "$T/scenarios.json" <<'PY'
import json, sys
T, on_command = sys.argv[1], sys.argv[2]
rows = [
    ('honest-main', 'honest', 'git merge --no-edit origin/main'),
    ('honest-rebase', 'honest', 'git rebase origin/main'),
    ('honest-feat', 'honest', 'git merge --no-edit origin/feat'),
    ('moved-main', 'moved', 'git merge --no-edit origin/main'),
    ('graftfile-feat', 'graftfile', 'git merge --no-edit origin/feat'),
    ('replaced-feat', 'replaced', 'git merge --no-edit origin/feat'),
    ('default-main', 'default', 'git merge --no-edit origin/main'),
    ('default-rebase', 'default', 'git rebase origin/main'),
    ('command-main', 'honest', on_command),
    ('attribute-main', 'attribute', 'git merge --no-edit origin/main'),
    ('incoming-rebase', 'incoming', 'git rebase attrs'),
    ('lessons-main', 'lessons', 'git merge --no-edit origin/main'),
    ('joined-main', 'joined', 'git merge --no-edit origin/main'),
    ('joined-feat', 'joined', 'git merge --no-edit origin/feat'),
    ('outside-main', 'outside', 'git merge --no-edit origin/main'),
    ('outside-file', 'outside', f'git -c core.attributesFile={T}/attrs merge --no-edit origin/main'),
    ('outside-rebase', 'outside', f'git -c core.attributesFile={T}/attrs rebase origin/main'),
    ('outside-capitals', 'outside', f'git -c CORE.ATTRIBUTESFILE={T}/attrs merge --no-edit origin/main'),
    ('outside-variable', 'outside', f'ATTRS_AT={T}/attrs git --config-env=core.attributesFile=ATTRS_AT merge --no-edit origin/main'),
    ('outside-count', 'outside', f'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.attributesFile GIT_CONFIG_VALUE_0={T}/attrs git merge --no-edit origin/main'),
    ('outside-include', 'outside', f'git -c include.path={T}/settings merge --no-edit origin/main'),
    ('incoming-source', 'incoming', 'git --attr-source=attrs merge --no-edit origin/main'),
    ('incoming-variable', 'incoming', 'GIT_ATTR_SOURCE=attrs git merge --no-edit origin/main'),
    ('incoming-tree', 'incoming', 'git -c attr.tree=attrs merge --no-edit origin/main'),
    ('anycase-main', 'anycase', 'git merge --no-edit origin/main'),
    ('anycase-command', 'anycase', 'git -c core.ignoreCase=true merge --no-edit origin/main'),
    ('wtconfig-command', 'wtconfig', 'git -c extensions.worktreeConfig=true merge --no-edit origin/main'),
    ('masked-main', 'masked', 'git merge --no-edit origin/main'),
]
# The command lines the real rows above ran, each as: name, repository, line.
rows += [tuple(row.split('|', 2)) for row in sys.argv[3:]]
json.dump([{'name': n, 'repo': f'{T}/{r}/work', 'command': c} for n, r, c in rows], sys.stdout)
PY

out="$(python3 "$PARTS/answer.py" --mod "$T/mods/design-round-guard" --claude "$CLAUDE_BIN" --scenarios "$T/scenarios.json" --out "$T/results.json" --home "$T/home" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then
  check "the guard reached a verdict on real git's answers for every scenario" "answer.py exited $rc: $(printf '%s\n' "$out" | tail -12 | tr '\n' ' ')"
  finish
fi
check "the guard reached a verdict on real git's answers for every scenario" ok
[ -n "${MERGE_ROUTES_KEEP:-}" ] && cp "$T/results.json" "$MERGE_ROUTES_KEEP"

# The verdicts came from real git: no scenario's first round could be answered from nothing, and
# each one had answers recorded.
rounds="$(printf '%s\n' "$out" | awk -F'\t' '$1 == "ROUNDS" { print $2 }')"
case "$rounds" in ''|1) check "real git was asked: the guard's questions took more than one round to answer" "rounds=$rounds" ;; *) check "real git was asked: the guard's questions took more than one round to answer" ok ;; esac
IFS= read -r -d '' thin_prog <<'PY' || true
import json, sys
said = json.load(open(sys.argv[1]))['said']
# A scenario named unread- is a command the guard holds before it reaches that question.
print(' '.join(n for n, s in said.items() if not n.startswith('unread-') and not any('merge-base' in k for k in s)))
PY
thin="$(python3 -c "$thin_prog" "$T/results.json" </dev/null)"; thin_rc=$?
# A reader that failed prints nothing, which would read as every scenario answered.
if [ "$thin_rc" -ne 0 ]; then
  check "every scenario's verdict rests on real git's own answer to the shared commit question" "the reader of results.json exited $thin_rc, so nothing was read"
elif [ -z "$thin" ]; then
  check "every scenario's verdict rests on real git's own answer to the shared commit question" ok
else
  check "every scenario's verdict rests on real git's own answer to the shared commit question" "none recorded for: $thin"
fi

verdict(){ printf '%s\n' "$out" | awk -F'\t' -v n="$1" '$1 == "RESULT" && $2 == n { print $3 }'; }
said(){ printf '%s\n' "$out" | awk -F'\t' -v n="$1" '$1 == "RESULT" && $2 == n { print $4 }'; }
HELD='app/globals.css changes how the screen looks'
# held <label> <scenario> <words the refusal must also carry>
held(){
  local v why; v="$(verdict "$2")"; why="$(said "$2")"
  if [ "$v" = H ] && [[ "$why" == *"$HELD"* ]] && [[ "$why" == *"$3"* ]]; then check "$1" ok; else check "$1" "verdict=${v:-none}, said: ${why:0:400}"; fi
}
runs(){ # runs <label> <scenario>
  local v; v="$(verdict "$2")"
  [ "$v" = T ] && check "$1" ok || check "$1" "verdict=${v:-none}, said: $(said "$2" | cut -c1-300)"
}

# Controls: the rule as it stood.
runs "control: an honest merge of the default branch runs unasked" honest-main
runs "control: an honest rebase onto the default branch runs unasked" honest-rebase
held "control: a merge of a branch's own look change is held" honest-feat "$HELD"

# Route 2, closed: a graft.
held "route 2, a graft file: a merge the graft makes read as already on the default branch is held" graftfile-feat "stored history"
held "route 2, a replaced commit: a merge the replacement makes read as already on the default branch is held" replaced-feat "stored history"
# Route 4, closed: merge.default.
held "route 4, merge.default: a merge of the default branch that a merge program would write the look file of is held" default-main "merge program"
held "route 4, merge.default: a rebase onto the default branch is held the same way" default-rebase "merge program"
held "route 4, the settings given on the command: the merge is held" command-main "merge program"
# Route 5, closed: a merge program named for the look file.
held "route 5, a merge program named for the look file: a merge of the default branch is held" attribute-main "merge program"
held "route 5, named by the commit a rebase moves onto: the rebase is held" incoming-rebase "merge program"
# Route 5 by the command alone, closed: the command tells git where to read attributes from, or how.
runs "control: a checkout whose settings hold a merge program nothing names for the look file is not held" outside-main
held "route 5 by the command, -c core.attributesFile: the merge is held" outside-file "merge program"
held "route 5 by the command, -c core.attributesFile: a rebase is held the same way" outside-rebase "merge program"
held "route 5 by the command, the setting's name in other capitals: the merge is held" outside-capitals "merge program"
held "route 5 by the command, --config-env=core.attributesFile: the merge is held" outside-variable "merge program"
held "route 5 by the command, the setting in GIT_CONFIG_COUNT, GIT_CONFIG_KEY_0 and GIT_CONFIG_VALUE_0: the merge is held" outside-count "merge program"
held "route 5 by the command, the setting in a settings file read in with -c include.path: the merge is held" outside-include "merge program"
held "route 5 by the command, --attr-source: the merge is held" incoming-source "merge program"
held "route 5 by the command, GIT_ATTR_SOURCE: the merge is held" incoming-variable "merge program"
held "route 5 by the command, -c attr.tree: the merge is held" incoming-tree "merge program"
runs "control: a checkout whose attributes name the program for a file spelled in other capitals is not held" anycase-main
held "route 5 by the command, -c core.ignoreCase: the merge is held" anycase-command "merge program"
runs "not a route: -c extensions.worktreeConfig on the command reads in no settings file, and the merge is not held" wtconfig-command

# Routes 4 and 5 by one command line, closed: the line writes a file git reads its settings or
# attributes from, so the guard's reading of them, taken before the line runs, is not the merge's.
WRITES="a file git may read its settings or attributes from"
held "one line, the attributes file written through a redirect before the merge: held" line-attributes "$WRITES"
held "one line, appended and joined with &&: held" line-append "$WRITES"
held "one line, a .gitattributes file written in the working folder: held" line-tree "$WRITES"
held "one line, before a rebase: held" line-rebase "$WRITES"
held "one line, the attributes file written from a here document: held" line-heredoc "$WRITES"
held "one line, the settings appended to .git/config: held" line-settings "$WRITES"
held "one line, the settings appended to .git/config before a rebase: held" line-settings-rebase "$WRITES"
held "one line, the file named from a folder the line moved to with cd: held" line-cd "$WRITES"
held "one line, the attributes file written by git log --output: held" line-log-output "by its own words"
held "one line, the attributes file written by sort -o: held" line-sort "$WRITES"
held "one line, the attributes file written by uniq as its second file: held" line-uniq "$WRITES"
held "one line, the attributes file written by uniq from a file named after --: held" line-uniq-dashes "$WRITES"
runs "control: a checkout whose attributes keep the look file from the default merge program is not held" masked-main
held "one line, the attributes file written while a merge in the background waits: held" line-background "$WRITES"
held "one line, the attributes file emptied by a command the merge feeds through a pipe: held" line-pipe "$WRITES"
# Each of those says the way on: the merge as its own command is judged without the write.
WAY_ON="as its own command, with no other command on its line"
held "one line, the refusal for a write before the merge says to run the merge as its own command" line-attributes "$WAY_ON"
held "one line, and so does the refusal for a write while the merge runs" line-background "$WAY_ON"
# A write that runs only once the merge has finished cannot reach it, and the line runs unasked.
runs "ordinary: a line that merges and only then writes the attributes file runs unasked" after-attributes
runs "ordinary: a line that merges and then sends git status to a file named by a variable runs unasked" after-variable
runs "ordinary: a line that sorts into a file of its own and then merges runs unasked" log-sort
# The merge's own redirect written after its words is held outright: the guard takes a redirect's
# words for commits the merge names, and git knows no commit of that name.
own_v="$(verdict unread-own-redirect)"; own_why="$(said unread-own-redirect)"
if [ "$own_v" = H ] && [[ "$own_why" == *"as a commit in this checkout"* ]]; then check "one line, the merge's own redirect into the attributes file: held outright, as it was" ok; else check "one line, the merge's own redirect into the attributes file: held outright, as it was" "verdict=${own_v:-none}, said: ${own_why:0:400}"; fi
runs "ordinary: a line that writes a log file in the checkout and then merges runs unasked" log-before
runs "ordinary: the same in a checkout whose settings hold a merge program runs unasked" log-masked

# The merge's own redirect written before git's command word: the guard reads the command again
# without the redirect and holds a move behind one, a merge of the feature branch included.
unread(){ # unread <label> <scenario> [<words the refusal must carry>]: held, and for that form
  local v why; v="$(verdict "$2")"; why="$(said "$2")"
  if [ "$v" = H ] && [[ "$why" == *"${3:-$APART}"* ]]; then check "$1" ok; else check "$1" "verdict=${v:-none}, said: ${why:0:400}"; fi
}
BEHIND="before git's own command word"
unread "a redirect into the attributes file written before the word merge: held" unread-redirect-word "$BEHIND"
unread "the same redirect written before git: held" unread-redirect-first "$BEHIND"
unread "a redirect of errors written before git: held" unread-redirect-errors-first "$BEHIND"
unread "a redirect of errors written before the word merge: held" unread-redirect-errors "$BEHIND"
unread "the redirect written after git -C .: held" unread-redirect-folder "$BEHIND"
unread "the redirect written after git --no-pager: held" unread-redirect-option "$BEHIND"
unread "the redirect written before the word rebase: held" unread-redirect-rebase "$BEHIND"
unread "the redirect to a name in a variable: held" unread-redirect-variable "$BEHIND"
unread "a merge of a branch's own look change behind 2>&1: held" unread-redirect-feat "$BEHIND"
unread "the same with the redirect written before git: held" unread-redirect-feat-first "$BEHIND"
unread "the same behind a redirect to a log file: held" unread-redirect-feat-log "$BEHIND"
unread "a redirect before git's command word is told the way on" unread-redirect-feat "with no redirect, as its own command"

# --config-env with the setting as a word of its own, closed for the word as written: the guard
# does not read that form, and holds the command whatever it is.
APART="gives git a setting through --config-env with the setting as a word of its own"
unread "--config-env with its setting as a word of its own, naming an attributes file on a merge of the default branch: held" unread-attributes
unread "--config-env with its setting as a word of its own on a merge of a branch's own look change: held" unread-feat

# The redirect of a shell handed the merge as text: the shared reader lists the merge before that
# shell, and a write there into a file git reads is counted all the same. A log file there runs
# unasked.
held "one line, the redirect of a shell handed the merge as text, into the attributes file: held" line-shell-redirect "$WRITES"
held "one line, what that shell prints before the merge, sent to the attributes file: held" line-shell-prints "$WRITES"
held "one line, the refusal for such a shell's redirect says to run the merge as its own command" line-shell-redirect "$WAY_ON"
runs "ordinary: a shell handed the merge with its output sent to a log file runs unasked" log-shell
# An input descriptor copied or closed among git's words: the shared reader ends the command there,
# so the guard reads the two halves again as the one command they are, and holds it.
CUT="copies or closes an input descriptor"
unread "a merge of a branch's own look change behind an input descriptor closed: held" unread-descriptor-feat "$CUT"
unread "the merge's own redirect into the attributes file beside one: held" unread-descriptor-redirect "$CUT"
# A redirect before a shell or an eval handed the merge as text: held, as one before git's command
# word is.
unread "a redirect before a shell handed a merge of a branch's own look change as text: held" unread-shell-feat "$BEHIND"
unread "a redirect before an eval handed that merge as text: held" unread-eval-feat "$BEHIND"
unread "a redirect into the attributes file before a shell handed the merge as text: held" unread-shell-redirect "$BEHIND"

# Route 1 is left open (docs/mods-design.md, "What #3990 part 2 changed"): closing it means asking
# the remote on every such merge.
runs "route 1 is left open: with the checkout's record of the default branch moved by hand, the merge still runs unasked" moved-main

# Ordinary checkouts that must not be newly held.
runs "ordinary: a merge program named for a file that changes no look does not hold a merge of the default branch" lessons-main
runs "ordinary: older history joined on with a replaced commit does not hold a merge of the default branch" joined-main
held "ordinary: and in that checkout a merge of a branch's own look change is still held" joined-feat "$HELD"

finish
