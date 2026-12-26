#!/usr/bin/env bash
# Tests for a merge or a push handed to a program no gate reads (claude-config#5432): the words
# of a merge or of a push standing behind a program the reader does not know (`arch -arm64`, `op
# run --`, `pnpm -C <dir> exec`, a function the command defines), the string su is told to run,
# a package runner's `run merge` behind its own options, the word push handed to a function
# whose body gives its words to git, and a function whose name holds a character outside
# letters, digits and underscore. A script file's commands are read as the same commands typed
# are, the words handed to a function of the script's own included.
#
# Run: bash ~/.claude/hooks/test-merge-handed.sh
#
# The reader is asked in the throwaway repositories of lib/merge-push-route-harness.sh, with
# python3 present, and every merge gate the hooks block registers is then handed one command of
# each kind as a hook payload. Nothing is merged or pushed.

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
mpr_make_feat
mpr_gates
DEEP="$WORK/deep"; fresh deep

# Assembled, never written out, so this file is not itself read as a merge on its way in.
MERGE="gh pr me""rge"

# Refused: a merge to both questions, untold, in a sentence that holds the words given.
saying() {  # $1 = command, $2 = words the sentence must hold, $3 = what
  if ! mt_is_pr_merge "$1" "$FEAT"; then fail "$3: mt_is_pr_merge read it as no merge: $1"; return; fi
  if ! mt_runs_merge "$1" "$FEAT"; then fail "$3: mt_runs_merge read it as no merge: $1"; return; fi
  if ! mt_api_merge_untold "$1"; then fail "$3: mt_api_merge_untold let it through as a merge it can name: $1"; return; fi
  if [ "$MT_API_ROUTE" != untold ]; then fail "$3: the route was [$MT_API_ROUTE], not untold: $1"; return; fi
  if holds "$MT_API_WHY" "$2"; then pass; else fail "$3: the sentence does not say [$2]: $MT_API_WHY"; fi
}
# Refused by name: the sentence says which program or function the words were handed to.
named() {  # $1 = command, $2 = the program or function, $3 = what
  saying "$1" "handed to $2, " "$3"
}
# The same for a command written to a script file and run by its path. Each row has a file of its
# own: an answer is kept for a command's text, and two rows with one file name would share it.
SCRIPTS=0
saying_script() {  # $1 = the script's text, $2 = words the sentence must hold, $3 = what
  SCRIPTS=$((SCRIPTS + 1))
  printf '%s\n' "$1" > "$FEAT/handed-$SCRIPTS.sh"
  saying "bash handed-$SCRIPTS.sh" "$2" "$3, in a script file"
  if holds "$MT_API_WHY" "handed-$SCRIPTS.sh"; then pass; else fail "$3, in a script file: the sentence does not name the file: $MT_API_WHY"; fi
  rm -f "$FEAT/handed-$SCRIPTS.sh"
}
named_script() {  # $1 = the script's text, $2 = the program or function, $3 = what
  saying_script "$1" "handed to $2, " "$3"
}
# Read as a merge the gates can name, as the same merge typed bare is.
judged() {  # $1 = command, $2 = what
  if ! mt_is_pr_merge "$1" "$FEAT"; then fail "$2: mt_is_pr_merge read it as no merge: $1"; return; fi
  if mt_runs_merge "$1" "$FEAT"; then pass; else fail "$2: mt_runs_merge read it as no merge: $1"; fi
}
still() {  # $1 = command, $2 = what ; no merge at all
  nomerge "$FEAT" "$1" "control: $2"
}
still_script() {  # $1 = the script's text, $2 = what
  SCRIPTS=$((SCRIPTS + 1))
  printf '%s\n' "$1" > "$FEAT/handed-$SCRIPTS.sh"
  nomerge "$FEAT" "bash handed-$SCRIPTS.sh" "control: $2, in a script file"
  rm -f "$FEAT/handed-$SCRIPTS.sh"
}

echo "merge-handed: a merge behind a program the reader does not know (#5432)"

named "op run -- $MERGE 7" "op" "a merge behind op run"
named "arch -arm64 $MERGE 7" "arch" "a merge behind arch"
named "uv run --directory $DEEP $MERGE 7" "uv" "a merge behind uv run --directory"
named "mise -C $DEEP exec -- $MERGE 7" "mise" "a merge behind mise -C"
named "poetry -C $DEEP run $MERGE 7" "poetry" "a merge behind poetry -C"
named "pnpm -C $DEEP exec $MERGE 7" "pnpm" "a merge behind pnpm -C exec"
named "yarn --cwd $DEEP exec $MERGE 7" "yarn" "a merge behind yarn --cwd exec"
named "npm --prefix $DEEP exec -- $MERGE 7" "npm" "a merge behind npm --prefix exec"
named "direnv exec $DEEP $MERGE 7" "direnv" "a merge behind direnv exec"
named "ssh host $MERGE 7" "ssh" "a merge behind ssh"
named "arch -arm64 /opt/homebrew/bin/gh pr merge 7" "arch" "a merge behind arch, gh by its path"
named "arch -arm64 gh -R acme/widget pr merge 7" "arch" "a merge behind arch, gh with a flag of its own"
named "op run -- env GH_TOKEN=x $MERGE 7" "op" "a merge behind op run and env"
named "if arch -arm64 $MERGE 7; then echo ok; fi" "arch" "a merge behind arch, in an if"
named "sudo arch -arm64 $MERGE 7" "arch" "a merge behind sudo and arch"
named "arch -arm64 gh api -X PUT repos/acme/widget/pulls/7/merge" "arch" "a merge by the API behind arch"
named "arch -arm64 bash -c '$MERGE 7'" "arch" "a shell told to merge, behind arch"
named_script "op run -- $MERGE 7" "op" "a merge behind op run"
named_script "arch -arm64 $MERGE 7" "arch" "a merge behind arch"
named_script "pnpm -C $DEEP exec $MERGE 7" "pnpm" "a merge behind pnpm -C exec"

echo "merge-handed: handed words are read as the same words typed are (#5432)"

named "ACT=merge; op run -- gh pr \$ACT 7" "op" "a merge whose action is a variable the command sets, behind op run"
named "arch -arm64 gh pr \"\$ACT\" 7 && echo merged" "arch" "a gh pr command whose action is a variable nothing sets, behind arch"
named "op run -- $MERGE \"\$N\"" "op" "a merge whose number is a variable, behind op run"
named "arch -arm64 curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge" "arch" "a merge by curl behind arch"
named "g() { \"\$@\"; }; g curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge" "g" "a merge by curl handed to a function"
named "g() { \"\$@\"; }; g eval \"$MERGE 7\"" "g" "an eval of a merge handed to a function"

echo "merge-handed: a script file run behind a program the reader does not know (#5432)"

printf '%s\n' '#!/usr/bin/env bash' "$MERGE 7 --squash" > "$FEAT/ship.sh"
printf '%s\n' '#!/usr/bin/env bash' 'git push origin HEAD:main' > "$FEAT/send.sh"
printf '%s\n' '#!/usr/bin/env bash' 'echo kept' > "$FEAT/kept.sh"
named "arch -arm64 bash ship.sh" "arch" "a script that merges, run by bash behind arch"
if holds "$MT_API_WHY" "ship.sh"; then pass; else fail "a script that merges, run by bash behind arch: the sentence does not name the file: $MT_API_WHY"; fi
named "op run -- bash send.sh" "op" "a script that pushes to the default branch, run by bash behind op run"
named "g() { \"\$@\"; }; g bash ship.sh" "g" "a script that merges, handed to a function behind bash"
named "su -c 'bash ship.sh'" "su" "a script that merges, in the string su -c runs"
named "g() { \"\$@\"; }; g source ./ship.sh" "g" "a script that merges, handed to a function behind source"
still "arch -arm64 bash kept.sh" "a script that merges nothing, run by bash behind arch"
still "g() { \"\$@\"; }; g bash kept.sh" "a script that merges nothing, handed to a function"
still "shellcheck -s bash kept.sh" "a check of a script that merges nothing, the shell named as an option's value"
still "cat ship.sh" "a look at a script that merges"
still "grep -n squash ship.sh" "a search of a script that merges"

echo "merge-handed: a shell named as a word is a script run only where it is handed something to run (#5432)"

# A shell's name is a word of many commands that run no shell: one behind a program no reading
# names is read as a run only where a word that could be its script or its -c text stands behind
# it, or its input is written on the command.
for cmd in "which bash" "which zsh" "which sh" "type bash" "man bash" "brew install bash" \
  "pgrep -fl bash" "apt-get install -y zsh" "file /bin/bash" "stat /bin/zsh" "codesign -dv /bin/sh" \
  "chsh -s /bin/zsh" "docker exec -it box sh" "docker run -it --rm img bash" \
  "kubectl exec -it pod -- sh" "tmux new -s work zsh" "arch -arm64 zsh" "ssh host bash" \
  "brew install python3 node bash" "which bash sh zsh" "mkdir sh" "touch scripts/bash" \
  "chmod +x scripts/sh" "docker exec -it box sh -l" "which bash > /dev/null 2>&1" \
  "which zsh >/dev/null" "which eval" "man source"; do
  still "$cmd" "a shell named as a word and handed nothing to run: $cmd"
done
judged "which bash; $MERGE 7 --squash" "a merge typed bare behind a command that names a shell"
if mt_api_merge_untold "which bash; $MERGE 7 --squash"; then fail "a merge typed bare behind a command that names a shell was refused as one nothing can name: $MT_API_WHY"; else pass; fi
named "foo bash -c '$MERGE 7'" "foo" "a shell told to merge, behind a program no reading names"
named "kubectl exec -it pod -- sh -c '$MERGE 7'" "kubectl" "a shell told to merge, behind kubectl exec"
named "foo sh ./ship.sh" "foo" "a script that merges, run by sh behind a program no reading names"
named "foo bash -x ship.sh" "foo" "a script that merges, behind a shell with an option of its own"
named "foo bash -o pipefail ship.sh" "foo" "a script that merges, behind a shell with an option that takes a value"
named "docker exec -it box sh ship.sh" "docker" "a script that merges, run by sh behind docker exec"
named "ssh host bash < ./ship.sh" "ssh" "a script that merges, written as the input of a shell behind ssh"
named "foo bash -s < ./ship.sh" "foo" "a script that merges, written as the input of a shell told to read it"
still "foo bash kept.sh > out.txt" "a script that merges nothing, run by bash behind a program, its output kept"
still "foo bash -c 'echo hi'" "a shell told to print, behind a program no reading names"
# Refused more than it need be, and named in the pull request: a shell's name as an option's
# value, with a file that merges as the next word, reads as that shell running the file.
named "shellcheck -s bash ship.sh" "shellcheck" "a check of a script that merges, the shell named as an option's value"
rm -f "$FEAT/ship.sh" "$FEAT/send.sh" "$FEAT/kept.sh"

echo "merge-handed: the reading ends on a long text (#5432)"

# Taking the quotes out of a whole script, a character at a time, is what bash 3.2 does to a
# pattern substitution: the suite's own clock is what fails a reading that does.
long="$(i=0; while [ "$i" -lt 3000 ]; do printf 'echo "line %s of a long script"\n' "$i"; i=$((i + 1)); done)"
still_script "$long"$'\n'"MSG=\"nothing to push\""$'\n'"echo \"\$MSG\"" "a long script that names push only in a message"
# Every word that can start a command starts one reading and no more, however many there are.
many="$(i=0; while [ "$i" -lt 24 ]; do printf ' sh'; i=$((i + 1)); done)"
still "echo$many merge" "a run of words that could each start a command, and no merge"

echo "merge-handed: many calls handed to a script's own function cost no start of the reader each (#5432)"

. "$HOOK_DIR/lib/wall-yardstick.sh" || fail "lib/wall-yardstick.sh is missing, so no reading's cost is judged"
PUSH_WORD="pu""sh"
COST_CALLS="${MERGE_HANDED_COST_CALLS:-150}"
lines_numbered() {
  local i="${2:-0}" end=$(( ${2:-0} + COST_CALLS ))
  while [ "$i" -lt "$end" ]; do printf "$1\n" "$i"; i=$((i + 1)); done
}
lines_numbered_twice() {
  local i=0
  while [ "$i" -lt "$COST_CALLS" ]; do printf "$1\n" "$i" "$i"; i=$((i + 1)); done
}
cost_row() {
  local unhanded_took
  printf '%s\n' "$2" > "$FEAT/cost-$1-unhanded.sh"
  printf '%s\n' "$3" > "$FEAT/cost-$1-handed.sh"
  wall_begin "cost-$1-unhanded"
  if mt_is_pr_merge "bash cost-$1-unhanded.sh" "$FEAT" || mt_runs_merge "bash cost-$1-unhanded.sh" "$FEAT"; then fail "$4: control: the commands handed to nothing read as a merge: $MT_ROUTE_WHY"; else pass; fi
  wall_took; unhanded_took="$WALL_TOOK"
  wall_begin "cost-$1-handed"
  if mt_is_pr_merge "bash cost-$1-handed.sh" "$FEAT" || mt_runs_merge "bash cost-$1-handed.sh" "$FEAT"; then fail "$4: read as a merge: $MT_ROUTE_WHY"; else pass; fi
  if wall_within_reference "$(awk -v t="$unhanded_took" -v times="$5" 'BEGIN { printf "%.3f", times * t }')" "$(wall_scaled 1)"; then pass
  else fail "$4: the reading $WALL_SAID, $5 times the $unhanded_took s that $COST_CALLS such commands take handed to nothing"; fi
  [ -z "${MERGE_HANDED_COST_CALLS:-}" ] || printf '  cost %s, %s calls: %s s handed, %s s handed to nothing\n' "$1" "$COST_CALLS" "$WALL_TOOK" "$unhanded_took"
  rm -f "$FEAT/cost-$1-unhanded.sh" "$FEAT/cost-$1-handed.sh"
}
RUNS_ITS_WORDS='run() { "$@"; }'
cost_row gh "$RUNS_ITS_WORDS"$'\n'"$(lines_numbered 'gh pr view %s --json mergeable' 5000)" \
  "$RUNS_ITS_WORDS"$'\n'"$(lines_numbered 'run gh pr view %s --json mergeable')" \
  "$COST_CALLS calls that hand a function of the script's own a gh command naming mergeable" 8
cost_row git "$RUNS_ITS_WORDS"$'\n'"$(lines_numbered "git log --grep=$PUSH_WORD-%s -1" 5000)" \
  "$RUNS_ITS_WORDS"$'\n'"$(lines_numbered "run git log --grep=$PUSH_WORD-%s -1")" \
  "$COST_CALLS calls that hand a function of the script's own a git command naming the word in a search" 5
cost_row functions "$(lines_numbered 'fn%s() { "$@"; }')"$'\n'"$(lines_numbered "git log --grep=$PUSH_WORD-of-%s -1" 5000)" \
  "$(lines_numbered 'fn%s() { "$@"; }')"$'\n'"$(lines_numbered_twice "fn%s git log --grep=$PUSH_WORD-of-%s -1")" \
  "$COST_CALLS functions of the script's own, each handed a git command once" 4

echo "merge-handed: a suite's handed push keeps its pass with no protocol setting anywhere in the file (#5432)"

SUITE_REPO="$WORK/suite"; fresh suite
mkdir -p "$SUITE_REPO/payload/hooks"
printf '#!/usr/bin/env bash\n' > "$SUITE_REPO/payload/hooks/run-all-tests.sh"
printf 'echo kept\n' > "$SUITE_REPO/payload/hooks/test-kept.sh"
git -C "$SUITE_REPO" add payload && git -C "$SUITE_REPO" commit -q -m "the runner and a suite"
git -C "$SUITE_REPO" checkout -q -b feature
commit "$SUITE_REPO" feature.txt
suite_passes() {
  { printf 'export GIT_ALLOW_PROTOCOL=file\n'; cat; } > "$SUITE_REPO/payload/hooks/test-$1.sh"
  nomerge "$SUITE_REPO" "bash payload/hooks/test-$1.sh" "control: a suite with the line that $2"
}
suite_held() {
  local cmd="bash payload/hooks/test-$1.sh"
  { printf 'export GIT_ALLOW_PROTOCOL=file\n'; cat; } > "$SUITE_REPO/payload/hooks/test-$1.sh"
  MT_API_WHY=""
  if mt_is_pr_merge "$cmd" "$SUITE_REPO" && mt_runs_merge "$cmd" "$SUITE_REPO" && mt_api_merge_untold "$cmd"; then
    if holds "$MT_API_WHY" 'its first line of code is export GIT_ALLOW_PROTOCOL=file'; then fail "a suite with the line that $2 is told of a line it already has: [$MT_API_WHY]"; else pass; fi
  else fail "a suite with the line that $2 was let through, and nothing keeps its pushes on this machine"; fi
}
suite_passes plain "hands its push to a function of its own" <<'EOF'
G() { git -C "$R" "$@"; }
G push -q origin main
EOF
suite_passes word "hands its push to a function of its own and names the word protocol with no dot" <<'EOF'
G() { git -C "$R" "$@"; }
echo "the protocol of this suite"
G push -q origin main
EOF
suite_held body "hands its push to a function whose body sets protocol.allow" <<'EOF'
G() { git -c protocol.allow=always -C "$R" "$@"; }
G push -q origin main
EOF
suite_held body-run "hands git's own words to a function whose body adds protocol.file.allow to them" <<'EOF'
run() { "$@" -c protocol.file.allow=always; }
run git -C "$R" push -q origin main
EOF
suite_held body-capitals "hands its push to a function whose body sets PROTOCOL.allow in capitals" <<'EOF'
G() { git -c PROTOCOL.allow=always -C "$R" "$@"; }
G push -q origin main
EOF
suite_held body-quoted "hands its push to a function whose body sets protocol.allow with quotes inside the word" <<'EOF'
G() { git -c pro"to"col.allow=always -C "$R" "$@"; }
G push -q origin main
EOF
suite_held body-nested "hands its push through a second function to one whose body sets protocol.allow" <<'EOF'
G() { git -c protocol.allow=always -C "$R" "$@"; }
ok() { "$@" && echo ok; }
ok G push -q origin main
EOF
suite_held elsewhere "sets protocol.allow in a command of its own and hands its push to a function" <<'EOF'
G() { git -C "$R" "$@"; }
G config protocol.allow always
G push -q origin main
EOF
suite_held later "hands its push to a function and sets protocol.ext.allow in a function it calls first" <<'EOF'
setup() { git config --global protocol.ext.allow always; }
G() { git -C "$R" "$@"; }
setup
G push -q origin main
EOF
suite_held comment "hands its push to a function and names protocol.allow in a comment" <<'EOF'
G() { git -C "$R" "$@"; }
# never set protocol.allow here
G push -q origin main
EOF

echo "merge-handed: the string su is told to run (#5432)"

named "su - me -c \"$MERGE 7\"" "su" "a merge in the string su -c runs, as another user"
named "su -c \"$MERGE 7\"" "su" "a merge in the string su -c runs"
named "su me -c '$MERGE 7 --squash'" "su" "a merge in the string su -c runs, in single quotes"
named "sudo su -c \"$MERGE 7\"" "su" "a merge in the string su -c runs, behind sudo"
named "su - me -c \"git push origin HEAD:main\"" "su" "a push in the string su -c runs"
named_script "su - me -c \"$MERGE 7\"" "su" "a merge in the string su -c runs"

echo "merge-handed: a package runner's run merge behind its own options (#5432)"

named "npm --prefix $DEEP run merge -- 7" "npm" "npm run merge behind --prefix"
named "pnpm -C $DEEP run merge -- 7" "pnpm" "pnpm run merge behind -C"
named "pnpm run merge -- 7" "pnpm" "pnpm run merge"
named "yarn --cwd $DEEP run merge 7" "yarn" "yarn run merge behind --cwd"
named_script "npm --prefix $DEEP run merge -- 7" "npm" "npm run merge behind --prefix"
# The form the merge tool's own reading knows keeps that reading, which the gates judge.
if mt_runs_merge "npm run merge -- 7" "$FEAT" && ! mt_api_merge_untold "npm run merge -- 7"; then pass
else fail "control: npm run merge, the form the tool reading knows, was refused as a merge nothing can name ($MT_API_WHY)"; fi

echo "merge-handed: a merge handed to a function as its arguments (#5432)"

named "g() { \"\$@\"; }; g $MERGE 7 --squash" "g" "a merge handed to a function that runs its arguments"
named "g() { cd $DEEP && \"\$@\"; }; g $MERGE 7" "g" "the same behind a cd in the function"
named "g() { pushd $DEEP; \"\$@\"; }; g $MERGE 7" "g" "the same behind a pushd in the function"
named "retry() { \"\$@\" || \"\$@\"; }; retry $MERGE 7 --squash" "retry" "a merge handed to a function that runs its arguments twice"
named "cd $DEEP && retry() { \"\$@\" || \"\$@\"; }; retry $MERGE 7 --squash" "retry" "the same behind a cd"
named "g() { \$*; }; g $MERGE 7" "g" "a merge handed to a function that runs \$*"
named "g() { \"\$1\" \"\$2\" \"\$3\" 7; }; g gh pr merge" "g" "a merge handed to a function word by word"
named "function g { \"\$@\"; }; g $MERGE 7" "g" "a merge handed to a function written with the keyword"
named "g() ( \"\$@\" ); g $MERGE 7" "g" "a merge handed to a function whose body is a subshell"
named "g() { \"\${@}\"; }; g $MERGE 7" "g" "a merge handed to a function that runs \${@}"
named "g() { eval \"\$@\"; }; g $MERGE 7" "g" "a merge handed to a function that evals its arguments"
named "g() { command \"\$@\"; }; g $MERGE 7" "g" "a merge handed to a function that runs its arguments behind command"
named "g() { local a=\"\$1\"; shift; \"\$a\" \"\$@\"; }; g $MERGE 7" "g" "a merge handed to a function that shifts its arguments"
named "g() { h \"\$@\"; }; h() { \"\$@\"; }; g $MERGE 7" "g" "a merge handed to a function that hands it to a second"
named ". ./lib.sh; g $MERGE 7" "g" "a merge handed to a function defined in a file the command sources"
named "g() { \"\$@\"; }; g git push origin HEAD:main" "g" "a push handed to a function that runs its arguments"
named "g() { ( \"\$@\" ); }; g $MERGE 7" "g" "a merge handed to a function whose braces open on a subshell"
# In a script file a function no file of the command defines is a program like any other.
named_script "g $MERGE 7 --squash" "g" "a merge handed to a function the script does not define"
named_script ". ./lib.sh"$'\n'"g git push origin HEAD:main" "g" "a push handed to a function of a file the script sources"

echo "merge-handed: the word push handed to a function that gives its words to git (#5432)"

named "g() { git -C \"\$1\" \"\$@\"; }; g . push origin HEAD:main" "g" "push handed to git \"\$@\" in a function"
named "g() { git -C \"\$1\" \$*; }; g . push origin HEAD:main" "g" "push handed to git \$* in a function"
named "g() { git -C \"\$1\" \"\$2\" origin HEAD:main; }; g . push" "g" "push handed as git's subcommand, \"\$2\""
named "g() { SUB=\"\$2\"; git -C \"\$1\" \$SUB origin HEAD:main; }; g . push" "g" "push handed as git's subcommand, by way of \$SUB"
named "g() { \"\${GIT:-git}\" -C \"\$1\" \"\${@:2}\"; }; g . push origin HEAD:main" "g" "push handed to a program named by \${GIT:-git}"
named "G=git; g() { \$G -C \"\$1\" \"\${@:2}\"; }; g . push origin HEAD:main" "g" "push handed to a program named by \$G"
named "g() { a=(git -C \"\$1\"); \"\${a[@]}\" \"\${@:2}\"; }; g . push origin HEAD:main" "g" "push handed to a program run from an array"
named "g() { git -C \$(dirname \$0) \"\${@:1}\"; }; g push origin HEAD:main" "g" "push handed to git behind a substitution"
named "g() { git -C \"\$1\" \"\$@\"; }; g . \"pu\"\"sh\" origin HEAD:main" "g" "push written in two quoted pieces, handed to a function"
named "g() { git \"\$@\"; }; g push origin HEAD:main" "g" "push handed to git \"\$@\" with no folder"
named "g () { git \"\$@\"; }; g push origin HEAD:main" "g" "the same, a blank before the parentheses"
named "function g () { git \"\$@\"; }; g push origin HEAD:main" "g" "the same, written with the keyword"
named "g() ( git \"\$@\" ); g push origin HEAD:main" "g" "the same, the body a subshell"
named "g() { h \"\$@\"; }; h() { git \"\$@\"; }; g push origin HEAD:main" "g" "push handed to a function that hands it to a second"
# No word handed at all: the subcommand is a variable the command sets to push on a line of its own.
saying "g() { git -C \"\$1\" \$SUB origin HEAD:main; }; SUB=push; g ." "the variable SUB" "push as git's subcommand, in a variable set outside the function"
saying_script "g() { git -C \"\$1\" \$SUB origin HEAD:main; }"$'\n'"SUB=push"$'\n'"g ." "the variable SUB" "push as git's subcommand, in a variable set outside the function"
saying_script "g() { git -C \"\$1\" \"\$SUB\" origin HEAD:main; }"$'\n'"export SUB=\"push\""$'\n'"g ." "the variable SUB" "the same, the variable exported and quoted"
saying_script "g() { git -C \"\$1\" \$SUB origin HEAD:main; }"$'\n'"SUB=push g ." "the variable SUB" "the same, the variable set in front of the call"

echo "merge-handed: a push behind a program the reader does not know (#5432)"

named "op run -- git push origin HEAD:main" "op" "a push behind op run"
named "arch -arm64 git push origin HEAD:main" "arch" "a push behind arch"
named "uv run --directory $DEEP git push origin HEAD:main" "uv" "a push behind uv run --directory"
named "mise -C $DEEP exec -- git push origin HEAD:main" "mise" "a push behind mise -C"
named "poetry -C $DEEP run git push origin HEAD:main" "poetry" "a push behind poetry -C"
named "pnpm -C $DEEP exec git push origin HEAD:main" "pnpm" "a push behind pnpm -C exec"
named "yarn --cwd $DEEP exec git push origin HEAD:main" "yarn" "a push behind yarn --cwd exec"
named "npm --prefix $DEEP exec -- git push origin HEAD:main" "npm" "a push behind npm --prefix exec"
named "arch -arm64 git -C $DEEP push origin HEAD:main" "arch" "a push behind arch, git with a folder"
named "arch -arm64 git push" "arch" "a push that names no branch, behind arch"
named_script "arch -arm64 git push origin HEAD:main" "arch" "a push behind arch"
# Refused by name whatever it pushes: the folder such a push runs in is not known, so the push of
# a branch of its own is not judged either.
named "op run -- git push origin feature" "op" "a push of the branch itself behind op run"
named "g() { git \"\$@\"; }; g push origin feature" "g" "a push of the branch itself handed to a function"
# Where another reading refuses the same command, its sentence names the cause more closely and
# is the one said. The handed push is the reason only where nothing else refuses.
saying_script "arch -arm64 git push origin HEAD:main"$'\n'"git -C \"\$T/w\" push origin main" "a folder that cannot be read before the script runs" "a push behind arch beside a push nothing can place"
saying_script "arch -arm64 git push origin HEAD:main"$'\n'"git push origin HEAD:main" "a command that is not of the harmless set (arch) in front of it" "a push behind arch in front of a push that can reach the default branch"
saying "arch -arm64 git push origin HEAD:main; git push origin HEAD:main" "a command that is not of the harmless set (arch) in front of it" "the same as typed"
named_script "arch -arm64 git push origin HEAD:main"$'\n'"git push origin feature" "arch" "a push behind arch beside a push of the branch itself, which nothing else refuses"
named "arch -arm64 git push origin HEAD:main; git push origin feature" "arch" "the same as typed"

echo "merge-handed: which handed word starts a gh or git command is the shared reader's to say (#5432)"

named "arch command git push origin HEAD:main" "arch" "a push behind arch and command"
named "arch -arm64 /usr/bin/git push origin HEAD:main" "arch" "a push behind arch, git by its path"
named "arch -arm64 git -c color.ui=never -C $DEEP push origin HEAD:main" "arch" "a push behind arch, git with a setting and a folder"
named "op run -- env GIT_TRACE=1 git push origin HEAD:main" "op" "a push behind op run and env"
named "op run -- command $MERGE 7" "op" "a merge behind op run and command"
named "arch rtk $MERGE 7" "arch" "a merge behind arch and rtk"
named "g() { arch -arm64 git \"\$@\"; }; g push origin HEAD:main" "g" "push handed to a function that hands its words to git behind a program"
named "g() { op run -- git -C \"\$1\" \"\${@:2}\"; }; g . push origin HEAD:main" "g" "the same, git with a folder"
still "open .github/workflows/push.yml" "a file whose path holds the letters of git and of push"
still "vim .gitignore push.txt" "two files, one named with the letters of git"
still "code highlight.txt merge.md" "two files, one named with the letters of gh"
still "arch -arm64 git status" "a git command that pushes nothing, behind arch"
still "arch -arm64 gh pr view 7" "a gh command that merges nothing, behind arch"
still "g() { arch -arm64 git \"\$@\"; }; g status" "a function that hands its words to git behind a program, handed no push"
still "g() { open \"\$1\" .gitignore; }; g push" "a function that hands a word to a program beside a file named with the letters of git"

echo "merge-handed: a redirection is no program, and the file it names is no handed word (#5432)"

# The merge itself: a merge to both questions that the gates can name, as the same merge typed
# bare is.
itself() {  # $1 = command, $2 = what
  if ! mt_is_pr_merge "$1" "$FEAT"; then fail "$2: mt_is_pr_merge read it as no merge: $1"; return; fi
  if ! mt_runs_merge "$1" "$FEAT"; then fail "$2: mt_runs_merge read it as no merge: $1"; return; fi
  if mt_api_merge_untold "$1"; then fail "$2: refused as a merge nothing can name ($MT_API_WHY): $1"; else pass; fi
}
itself "2>/dev/null $MERGE 7 --squash" "a merge behind an error redirection"
itself "> /dev/null $MERGE 7 --squash" "a merge behind an output redirection whose file is the next word"
itself "</dev/null A=1 $MERGE 7 --squash" "a merge behind input and an assignment"
itself "&> out.txt $MERGE 7 --squash" "a merge behind a redirection of both outputs"
itself "2>&1 $MERGE 7 --squash" "a merge behind a redirection to a descriptor"
itself "2>> log.txt $MERGE 7 --squash" "a merge behind an appending redirection"
itself "<<< x $MERGE 7 --squash" "a merge behind a here string"
itself "$MERGE 7 --squash 2>/dev/null" "a merge with an error redirection after it"
itself "$MERGE 7 --squash >> log.txt 2>&1" "a merge with two redirections after it"
itself "$MERGE 7 --squash >&2" "a merge with its output sent to a descriptor"
itself "$MERGE 7 --squash &>> log.txt" "a merge with both outputs appended to a file"
itself "$MERGE 7 --squash < /dev/null" "a merge with its input named"
itself "$MERGE 7 --squash <<EOF"$'\n'"x"$'\n'"EOF" "a merge with a heredoc"
# A redirection beside a program no gate reads changes nothing of what that program is handed.
named "2>/dev/null arch -arm64 $MERGE 7" "arch" "a merge behind arch, a redirection in front"
named "> out.txt arch -arm64 $MERGE 7" "arch" "the same, the file the next word"
named "</dev/null A=1 arch -arm64 $MERGE 7" "arch" "the same, input and an assignment in front"
named "arch -arm64 $MERGE 7 2>/dev/null" "arch" "a merge behind arch, a redirection after"
named "arch -arm64 $MERGE 7 >> log.txt 2>&1" "arch" "the same, two redirections after"
named "arch 2>/dev/null -arm64 $MERGE 7" "arch" "a merge behind arch, a redirection among its options"
named "arch -arm64 $MERGE 7 <<EOF"$'\n'"x"$'\n'"EOF" "arch" "a merge behind arch, with a heredoc"
named "mytool 2>&1 $MERGE 7" "mytool" "a merge behind a redirection to a descriptor, which names no file"
named "mytool > out.txt $MERGE 7" "mytool" "a merge behind a redirection and its file"
named "mytool > \$(mktemp) $MERGE 7" "mytool" "the same, the file named by a substitution"
named "mytool >& out.txt $MERGE 7" "mytool" "the same, both outputs in the older spelling"
named "> out.txt op run -- git push origin HEAD:main" "op" "a push behind op run, a redirection in front"
named "op run -- git push origin HEAD:main >> log.txt 2>&1" "op" "a push behind op run, redirections after"
named_script "arch -arm64 $MERGE 7 2>/dev/null" "arch" "a merge behind arch, a redirection after"
named_script "2>/dev/null arch -arm64 git push origin HEAD:main" "arch" "a push behind arch, a redirection in front"
# The file a redirection names is never a word the program is handed, whatever it is called.
still "mytool status > git push" "a file named git that a program's output goes to"
still "mytool status >> git push" "the same, appended to"
still "mytool report 2> gh pr merge 7" "a file named gh that a program's errors go to"
still "mytool report &> gh pr merge 7" "a file named gh that both outputs go to"
still "mytool report >& gh pr merge 7" "the same, in the older spelling"
still "mytool list < git push origin HEAD:main" "a file named git that a program reads"
still "mytool 3<> git push" "a file named git opened both ways"
still "mytool <<< git push" "a here string that is the word git"
still "mytool merge > curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge" "a file named curl that a program's output goes to"
still "mytool >> bash scripts/ship.sh" "a file named bash that a program's output is appended to"
still "git push origin feature 2>&1 | tee push.log" "a push of the branch itself with a redirection"
still_script "mytool status > git push" "a file named git that a program's output goes to"

echo "merge-handed: the programs known to run none of their words (#5432)"

# MT_RUNS_NO_WORD: their words are no command.
for prog in echo printf print true : test '[' ls cat head tail grep wc; do
  still "$prog $MERGE 7" "a merge's bare words handed to $prog"
done
still "echo git push origin HEAD:main" "a push's bare words handed to echo"
still "env GH_TOKEN=abc echo $MERGE 7" "a merge's bare words handed to echo behind env"
still "X=echo; \$X git push origin HEAD:main" "a push's bare words handed to a variable set once to echo"
still "cat ship.sh | grep bash" "a pipe into grep that only names a shell"
still_script "echo $MERGE 7" "a merge's bare words handed to echo"
# A name the command gives a function or an alias, or sets twice, is off the list, and so is
# every program not on it: nothing says such a program only prints its words.
named "echo() { \"\$@\"; }; echo $MERGE 7" "echo" "a merge handed to a function named echo"
named "function echo { \"\$@\"; }; echo git push origin HEAD:main" "echo" "a push handed to a function named echo"
named "alias echo='sh -c'; echo $MERGE 7" "echo" "a merge handed to echo beside an alias"
named "X=echo; X=arch; \$X git push origin HEAD:main" "\$X" "a push handed to a variable set twice"
named "say $MERGE 7" "say" "a merge's bare words handed to a program not on the list"
named "say() { printf '%s\\n' \"\$*\"; }; say $MERGE 7" "say" "a merge's words handed to a function that prints them, bare"
still "print -r -- $MERGE 7" "a merge's bare words handed to print behind its options"
named "print() { \"\$@\"; }; print $MERGE 7" "print" "a merge handed to a function named print"
echo "merge-handed: a function or an alias anywhere in the command, worked out for each reading (#5708)"
named "echo $MERGE 7; echo() { \"\$@\"; }" "echo" "a merge handed to echo, a function named echo defined after it"
named "grep git push origin HEAD:main; grep() { \"\$@\"; }" "grep" "a push handed to grep, a function named grep defined after it"
named "printf $MERGE 7; alias printf='sh -c'" "printf" "a merge handed to printf, an alias defined after it"
named "true; g() { :; }; wc $MERGE 7; wc() { \"\$@\"; }; h() { :; }" "wc" "a merge handed to wc among other functions, one of them named wc"
still_script "alias echo='sh -c'"$'\n'"echo $MERGE 7" "left unread: a merge handed to echo beside an alias, which a script does not expand"
named_script "echo $MERGE 7"$'\n'"echo() { \"\$@\"; }" echo "a merge handed to echo, a script's own function named echo defined after it"
named_script "echo() { \"\$@\"; }"$'\n'"echo $MERGE 7" echo "a merge handed to echo, a script's own function named echo defined before it"
named_script "function wc { \"\$@\"; }"$'\n'"wc $MERGE 7" wc "a merge handed to wc, a script's own function defined with the word function"
named_script "echo() { \"\$@\"; }"$'\n'"echo git push origin HEAD:main" echo "a push handed to echo, a script's own function named echo"
still_script "printf '%s\\n' 'echo() { :; }'"$'\n'"echo $MERGE 7" "a merge's bare words handed to echo in a script that only prints a function named echo"
named_script "echo \\"$'\n'"() { \"\$@\"; }"$'\n'"echo $MERGE 7" echo "a merge handed to echo, a script's own function whose definition a backslash carries onto a second line"
named_script "ec\\"$'\n'"ho() { \"\$@\"; }"$'\n'"echo $MERGE 7" echo "a merge handed to echo, a script's own function whose name a backslash splits over two lines"
named_script "echo (\\"$'\n'") { \"\$@\"; }"$'\n'"echo $MERGE 7" echo "a merge handed to echo, a script's own function whose parentheses a backslash splits over two lines"
named_script "function \\"$'\n'"wc { \"\$@\"; }"$'\n'"wc $MERGE 7" wc "a merge handed to wc, a script's own function whose name stands a line below the word function"
named_script "#c\\"$'\n'"echo() { \"\$@\"; }"$'\n'"echo $MERGE 7" echo "a merge handed to echo, a script's own function defined below a comment that ends in a backslash"
still_script "echo one \\"$'\n'"two"$'\n'"echo $MERGE 7" "a merge's bare words handed to echo in a script whose only continued line defines nothing"
named_script "e\\cho() { \"\$@\"; }"$'\n'"echo $MERGE 7" echo "a merge handed to echo, a script's own function whose name holds a backslash"
named_script "ec\"\"ho() { \"\$@\"; }"$'\n'"echo $MERGE 7" echo "a merge handed to echo, a script's own function whose name holds a pair of quotes"
named_script "ec''ho ( ) { \"\$@\"; }"$'\n'"echo $MERGE 7" echo "a merge handed to echo, a script's own function whose name holds a pair of single quotes"
printf 'ec\000ho() { "$@"; }\necho %s 7\n' "$MERGE" > "$FEAT/handed-nul.sh"
saying "bash handed-nul.sh" "handed to echo, " "a merge handed to echo, a script's own function whose name a NUL byte splits, which the shell drops, in a script file"
rm -f "$FEAT/handed-nul.sh"
BIG_EARLY="echo() { \"\$@\"; }"$'\n'"$(i=0; while [ "$i" -lt 1700 ]; do printf '# line %s of a long script, padded so the file is larger than a pipe holds at once\n' "$i"; i=$((i + 1)); done)"$'\n'"echo $MERGE 7"
for big in ignored default plain; do printf '%s\n' "$BIG_EARLY" > "$FEAT/handed-big-$big.sh"; done
[ "$(wc -c < "$FEAT/handed-big-ignored.sh")" -gt 100000 ] && pass || fail "the long script was not built past 100 KB"
set -o pipefail
trap '' PIPE
saying "bash handed-big-ignored.sh" "handed to echo, " "a merge handed to echo, a function defined on the first line of a script over 100 KB, read under pipefail with the broken pipe signal ignored"
trap - PIPE
saying "bash handed-big-default.sh" "handed to echo, " "the same, read under pipefail with the broken pipe signal as the suite found it"
set +o pipefail
saying "bash handed-big-plain.sh" "handed to echo, " "the same, read without pipefail"
rm -f "$FEAT/handed-big-ignored.sh" "$FEAT/handed-big-default.sh" "$FEAT/handed-big-plain.sh"
LIST_AS_SHIPPED="$MT_RUNS_NO_WORD"; MT_RUNS_NO_WORD="${MT_RUNS_NO_WORD}note "
still_script "note $MERGE 7" "a merge's bare words handed to a name added to the list of words that run nothing, with no function of that name"
named_script "note() { \"\$@\"; }"$'\n'"note $MERGE 7" note "a merge handed to a script's own function under a name added to the list of words that run nothing"
MT_RUNS_NO_WORD="$LIST_AS_SHIPPED"
ps__forget
named "alias echo='sh -c'; echo $MERGE 7" "echo" "a merge handed to echo beside an alias, first read after the readings are dropped"
ps__forget
still "true; echo $MERGE 7" "a merge's bare words handed to echo, read at the same place after the readings are dropped"
ps__forget
named "cat() { \"\$@\"; }; cat $MERGE 7" "cat" "a merge handed to a function named cat, first read after the readings are dropped"
ps__forget
still "true() { :; }; cat $MERGE 7" "a merge's bare words handed to cat, read at the same place after the readings are dropped"
ps__forget
still "true() { :; }; echo $MERGE 7" "a merge's bare words handed to echo beside a function named true, first read after the readings are dropped"
ps__forget
named "echo() { :; }; echo $MERGE 7" "echo" "a merge handed to a function named echo, read at the same place after the readings are dropped"
ps__forget
still "true; grep git push origin HEAD:main" "a push's bare words handed to grep, first read after the readings are dropped"
ps__forget
named "alias grep='sh -c'; grep git push origin HEAD:main" "grep" "a push handed to grep beside an alias, read at the same place after the readings are dropped"
# A name added to, or given an element, is set a second time.
named "X=echo; X+=x; \$X git push origin HEAD:main" "\$X" "a push handed to a variable set and then added to"
named "X=echo; X[0]=arch; \$X git push origin HEAD:main" "\$X" "a push handed to a variable set and then given an element"
# The shell's own words for a choice and a test run none of the words they are written with.
still "select x in $MERGE 7; do echo \"\$x\"; done" "a merge's bare words as the list of a select"
still "select x in git push origin HEAD:main; do echo \"\$x\"; done" "a push's bare words as the list of a select"
still "[[ gh == pr || merge == 7 ]]" "a merge's words in a test"
still "[[ -n gh && pr != merge ]] && echo 7" "a merge's words in a test, in front of a command"

echo "merge-handed: a program named by a path (#5432)"

# A path names whatever file is there, so its words are read as any unknown program's are.
named "./tool $MERGE 7" "./tool" "a merge handed to a program in this folder"
named "scripts/tool $MERGE 7" "scripts/tool" "a merge handed to a program in a folder below"
named "~/bin/tool $MERGE 7" "~/bin/tool" "a merge handed to a program in the home folder"
named "\$HOME/bin/tool $MERGE 7" "\$HOME/bin/tool" "a merge handed to a program under a folder a variable names"
named "./node_modules/.bin/dotenv -- $MERGE 7" "./node_modules/.bin/dotenv" "a merge handed to a package's program by its path"
named "../tool git push origin HEAD:main" "../tool" "a push handed to a program in the folder above"
named "./tool git push origin feature" "./tool" "a push of the branch itself handed to a program in this folder"
named "./wrap.sh $MERGE 7" "./wrap.sh" "a merge handed to a script file that is not there"
named "./tool bash -c '$MERGE 7'" "./tool" "a shell told to merge, behind a program in this folder"
saying "./tool run merge" "handed to ./tool, in a form no gate reads" "the package script named merge behind a program in this folder"
named "/usr/local/bin/tool $MERGE 7" "/usr/local/bin/tool" "a merge handed to a program in a system folder"
# A file in this folder named as a listed program is whatever file is there.
named "./echo $MERGE 7" "./echo" "a merge handed to a file named echo in this folder"
printf '%s\n' '#!/usr/bin/env bash' 'echo kept' > "$FEAT/kept.sh"
printf '%s\n' '#!/usr/bin/env bash' "$MERGE 7 --squash" > "$FEAT/ship.sh"
named "./kept.sh $MERGE 7" "./kept.sh" "a merge handed to a script file that merges nothing itself"
named "./tool bash ship.sh" "./tool" "a script that merges, run by bash behind a program in this folder"
saying "./ship.sh" "ship.sh" "a script that merges, run by its path"
still "./kept.sh" "a script that merges nothing, run by its path"
still "./kept.sh --flag value" "a script that merges nothing, run by its path with words of its own"
rm -f "$FEAT/kept.sh" "$FEAT/ship.sh"
# A listed program by its path in a system folder is that program, unless the command gives the
# name a function or an alias.
still "/bin/echo $MERGE 7" "a merge's bare words handed to echo by its path"
still "/usr/bin/printf '%s\\n' $MERGE 7" "a merge's bare words handed to printf by its path"
named "echo() { \"\$@\"; }; /bin/echo $MERGE 7" "/bin/echo" "a merge handed to echo by its path beside a function of that name"
still "./tool --flag value" "a program in this folder handed no command's words"
still "./tool git status" "a program in this folder handed a git command that pushes nothing"
still "./tool gh pr view 7" "a program in this folder handed a gh command that merges nothing"

echo "merge-handed: a runner's count whose end cannot be told (#5432)"

# The reader gives a record from each word of such a count on. The ones that start inside the
# count are no command, so the merge behind it is judged as the same merge typed bare is.
judged "repeat \$[ 1 + \"2 -2\" ] $MERGE 7 --squash" "a merge behind repeat with a quoted count"
judged "timeout \$[ 60 + \"2 -2\" ] $MERGE 7 --squash" "a merge behind timeout with a quoted count"
if mt_api_merge_untold "repeat \$[ 1 + \"2 -2\" ] $MERGE 7 --squash"; then fail "a merge behind repeat with a quoted count was refused as one nothing can name: $MT_API_WHY"; else pass; fi
if mt_api_merge_untold "timeout \$[ 60 + \"2 -2\" ] $MERGE 7 --squash"; then fail "a merge behind timeout with a quoted count was refused as one nothing can name: $MT_API_WHY"; else pass; fi
still "repeat \$[ 1 + \"2 -2\" ] git push origin feature -o \"a b\"" "a branch pushed to its own name behind a quoted count"
still "noglob ( $MERGE 7 )" "a group in parentheses behind a modifier, which no shell runs"
# A program behind the count is still a program no gate reads.
named "repeat \$[ \"1\" ] pnpm -C $DEEP exec $MERGE 7" "pnpm" "a merge behind a quoted count and pnpm exec"
named "repeat \$[ \"1\" ] arch -arm64 ] $MERGE 7" "arch" "a merge behind a quoted count and a program handed a closing bracket"

echo "merge-handed: words handed to a script's own function are read as the same words typed are (#5432)"

both() {
  named "${1//$'\n'/; }" "$2" "$3, typed"
  named_script "$1" "$2" "$3"
}
both "g() { \"\$@\"; }"$'\n'"g $MERGE 7 --squash" g "a merge handed to a function that runs its words"
both "g() { cd $DEEP && \"\$@\"; }"$'\n'"g $MERGE 7" g "a merge handed to a function that runs its words behind a cd"
both "g() { pushd $DEEP; \"\$@\"; }"$'\n'"g $MERGE 7" g "a merge handed to a function that runs its words behind a pushd"
both "g() { \"\$@\"; }"$'\n'"g git push origin HEAD:main" g "a push to the default branch handed to a function that runs its words"
both "g() { \"\$@\"; }"$'\n'"g git push origin feature" g "a push of the branch itself handed to a function that runs its words"
both "g() { git -C \"\$1\" \"\$@\"; }"$'\n'"g . push origin HEAD:main" g "push handed to a function that gives its words to git"
both "g() { git -C \"\$1\" \$*; }"$'\n'"g . push origin HEAD:main" g "push handed to a function that gives its words to git unquoted"
both "g() { git -C \"\$1\" \"\$2\" origin HEAD:main; }"$'\n'"g . push" g "push handed as the subcommand of a function's git"
both "g() { \"\${GIT:-git}\" -C \"\$1\" \"\${@:2}\"; }"$'\n'"g . push origin HEAD:main" g "push handed to a function whose program is a variable with a default"
both "G=git"$'\n'"g() { \$G -C \"\$1\" \"\${@:2}\"; }"$'\n'"g . push origin HEAD:main" g "push handed to a function whose program is a variable"
both "g() { a=(git -C \"\$1\"); \"\${a[@]}\" \"\${@:2}\"; }"$'\n'"g . push origin HEAD:main" g "push handed to a function whose program is an array"
both "g() { git -C \"\$1\" \"\$@\"; }"$'\n'"g . \"pu\"\"sh\" origin HEAD:main" g "push in two quoted halves handed to a function that gives its words to git"
both "g() { git \"\$@\"; }"$'\n'"g push origin feature" g "a push of the branch itself handed to a function that gives its words to git"
named_script "g() { ( cd \"\$1\" && shift && \"\$@\" ); }"$'\n'"g . $MERGE 7" g "a merge handed to a function whose braces open on a subshell"
named_script "G() { git -C \"\$R\" \"\$@\"; }"$'\n'"G push -q origin main" G "push handed to a helper that pushes between repositories its variable names"
named_script "eq() { [ \"\$1\" = \"\$2\" ]; }"$'\n'"eq $MERGE 7 \"\$out\"" eq "a merge's bare words handed to a function that compares them"
printf '%s\n' "g() { git -C \"\$1\" \"\$@\"; }" > "$FEAT/handed-lib.sh"
named_script ". ./handed-lib.sh"$'\n'"g $MERGE 7" g "a merge handed to a function another file of the run defines"
rm -f "$FEAT/handed-lib.sh"
still_script "g() { git -C \"\$1\" \"\$@\"; }"$'\n'"g . status"$'\n'"g . log --oneline -3" "a function that gives its words to git, handed status and log"
still_script "eq() { [ \"\$1\" = \"\$2\" ]; }"$'\n'"eq \"$MERGE 7\" \"\$out\"" "a merge's words in one quoted word handed to a function that compares them"
still_script "eq() { [ \"\$1\" = \"\$2\" ]; }"$'\n'"eq \"git push origin main\" \"\$out\"" "a push's words in one quoted word handed to a function that compares them"

echo "merge-handed: a function named as the shell names one (#5432)"

# Each is read as the same function with a plain name is: a merge the gates can name.
judged "m() ( $MERGE 7 ); m" "control: a function with a plain name and a subshell body"
judged "m+() ( $MERGE 7 ); m+" "a function named m+ with a subshell body"
judged "m+() { $MERGE 7; }; m+" "a function named m+ with a brace body"
judged "m@x() ( $MERGE 7 ); m@x" "a function named m@x with a subshell body"
judged "m,() ( $MERGE 7 ); m," "a function named m, with a subshell body"
judged "m%() ( $MERGE 7 ); m%" "a function named m% with a subshell body"
judged "9m() ( $MERGE 7 ); 9m" "a function whose name opens on a digit, with a subshell body"
judged "m+ () ( $MERGE 7 ); m+" "a function named m+, a blank before the parentheses"
judged "m+() ( $MERGE 7 )" "a function named m+ that is only defined, read as the plain name is"
saying "m+() ( git push origin HEAD:main ); m+" "the default branch" "a push in a function named m+ with a subshell body"
# Beside a cd the merge is one no gate can place, refused in the sentence that names the function.
saying "m+() ( $MERGE 7 ); cd $DEEP; m+" "the shell function m+" "a merge in a function named m+, beside a cd"
saying "m() ( $MERGE 7 ); cd $DEEP; m" "the shell function m" "control: the same with a plain name"
saying "m() { ( $MERGE 7 ); }; cd $DEEP; m" "the shell function m" "a merge in a function whose braces open on a subshell, beside a cd"
saying_script "m+() ( $MERGE 7 )"$'\n'"m+" "it runs gh pr merge" "a merge in a function named m+ with a subshell body"

echo "merge-handed: what is still no merge (#5432)"

still "echo \"$MERGE 7\"" "a merge's words in a quoted string"
still "grep -n \"$MERGE\" notes.txt" "a search for a merge's words"
still "grep -c \"$MERGE\" notes.txt" "a count of a merge's words"
still "git commit -m \"arch -arm64 $MERGE 7 is now refused\"" "a commit message that holds the refused command"
still "gh issue comment 5432 --body \"op run -- $MERGE 7 is read as no merge\"" "a comment that holds the refused command"
still "gh pr view 7" "a look at a pull request"
still "for x in $MERGE 7; do echo \"\$x\"; done" "a list of words a for loop walks"
still "n=\$(grep -c merge notes.txt); echo \"\$n\"" "a name set from a substitution"
still "eq \"\$(flag_of '$MERGE 7')\" acme/widget" "a merge's words in a single quoted string inside a substitution"
still "op run -- npm test" "op run in front of a test run"
still "op run -- gh pr view 7" "op run in front of a look at a pull request"
still "op run -- git fetch origin" "op run in front of a fetch"
still "arch -arm64 brew install gh" "arch in front of an install of gh"
still "arch -arm64 git status" "arch in front of git status"
still "uv run --directory $DEEP pytest -k merge" "uv run in front of a test named merge"
still "uv run python tools/lesson-merge.py --check" "uv run in front of a tool with merge in its name"
still "pnpm -C $DEEP exec tsc" "pnpm exec in front of a compiler"
still "pnpm -C $DEEP run build" "pnpm run build"
still "npm --prefix $DEEP run build" "npm run build behind --prefix"
still "npm --prefix $DEEP test" "npm test behind --prefix"
still "npm run merge-ready" "npm run merge-ready, which only reports"
still "yarn --cwd $DEEP test" "yarn test behind --cwd"
still "su -c \"ls\"" "su told to list"
still "su - me -c \"git status\"" "su told to run git status"
still "docker push acme/widget:latest" "a push that is not git's"
still "rg -n merge payload/hooks/lib/merge-target.sh" "a search for the word merge"
still "git -C $DEEP log --oneline -3 --merges" "a log of merges"
still "retry() { \"\$@\" || \"\$@\"; }; retry npm test" "a function that runs its arguments, handed a test run"
still "run() { echo \"+ \$*\"; \"\$@\"; }; run git status" "a function that runs its arguments, handed git status"
# A typed function that gives its words to git is refused for its subcommand, which is no plain
# word, whatever it is handed (#5456). One that writes the subcommand out is left alone.
saying "g() { git \"\$@\"; }; g status" "not written as a plain word" "a function that gives its words to git, handed status"
saying "g() { git \"\$@\"; }; g log --oneline -3" "not written as a plain word" "a function that gives its words to git, handed log"
still "g() { git -C \"\$1\" status; }; g ." "a function that runs git status in a folder it is handed"
still "g() { git -C \"\$1\" log --oneline -3; }; g $DEEP" "a function that runs git log in a folder it is handed"
still "log() { echo \"\$@\"; }; log merged pr 7" "a function that prints its arguments"
still "die() { echo \"\$*\" >&2; exit 1; }; [ -f x ] || die \"no merge base\"" "a function that prints a message"
still "say() { printf '%s\\n' \"\$*\"; }; say \"$MERGE 7 is refused\"" "a function handed a merge's words in one quoted word"
still "count() { grep -c \"\$1\" \"\$2\"; }; count push notes.txt" "a function that searches for the word push"
still "each() { for x in \"\$@\"; do echo \"\$x\"; done; }; each merge push" "a function that prints the words merge and push"
still "check() { grep -q \"\$1\" notes.txt && echo ok; }; check merge" "a function that searches for the word merge"
still "f() { gh pr \"\$@\"; }; f view 7" "a function that gives its words to gh pr, handed view"
still "m+() ( echo plus ); m+" "a function named m+ that merges nothing"
still "m+() ( gh pr view 7 ); m+" "a function named m+ that looks at a pull request"
still_script "retry() { \"\$@\" || \"\$@\"; }"$'\n'"retry npm test" "a function that runs its arguments, handed a test run"
still_script "run() { echo \"+ \$*\"; \"\$@\"; }"$'\n'"run git status" "a function that runs its arguments, handed git status"
still_script "g() { git \"\$@\"; }"$'\n'"g status" "a function that gives its words to git, handed status"
still_script "fail() { echo \"FAIL: \$1\"; failed=\$((failed + 1)); }"$'\n'"fail \"a merge was not read\"" "a suite's own fail, handed a sentence"
still_script "eq() { if [ \"\$1\" = \"\$2\" ]; then echo ok; else echo \"\$3: push\"; fi; }"$'\n'"eq a a \"the merge\"" "a suite's own eq"
still_script "ask() { \"\$2\" \"\$1\"; }"$'\n'"is_push() { case \"\$1\" in *x*) return 0 ;; esac; return 1; }"$'\n'"sub() { is_push \"\$1\" push; }"$'\n'"ask a sub" "a library whose function is handed the word push beside one that runs a function it is handed"
still_script "arch -arm64 npm ci" "arch in front of an install"
still_script "op run -- npm test" "op run in front of a test run"
still_script "echo \"$MERGE 7\"" "a merge's words in a quoted string"
still_script "m+() ( echo plus )"$'\n'"m+" "a function named m+ that merges nothing"

echo "merge-handed: refused by every merge gate (#5432)"

# The issue's rule: a command that may run a merge or a push through a function's arguments or
# a runner the reader does not know is refused by every gate, never read as no merge.
count=0
while IFS= read -r h; do
  [ -n "$h" ] || continue
  count=$((count + 1))
  while IFS= read -r x; do
    [ -n "$x" ] || continue
    x="${x//@M@/$MERGE}"; x="${x//@D@/$DEEP}"
    out="$(gate "$h" "$FEAT" "$x")"
    if refused "$out"; then pass; else fail "$h let through [$x]: $out"; fi
  done <<'ROWS'
arch -arm64 @M@ 7
op run -- @M@ 7
uv run --directory @D@ @M@ 7
mise -C @D@ exec -- @M@ 7
poetry -C @D@ run @M@ 7
pnpm -C @D@ exec @M@ 7
yarn --cwd @D@ exec @M@ 7
su - me -c "@M@ 7"
npm --prefix @D@ run merge -- 7
g() { "$@"; }; g @M@ 7 --squash
g() { cd @D@ && "$@"; }; g @M@ 7
g() { git -C "$1" "$@"; }; g . push origin HEAD:main
g() { git -C "$1" $*; }; g . push origin HEAD:main
g() { git -C "$1" "$2" origin HEAD:main; }; g . push
g() { "${GIT:-git}" -C "$1" "${@:2}"; }; g . push origin HEAD:main
G=git; g() { $G -C "$1" "${@:2}"; }; g . push origin HEAD:main
g() { a=(git -C "$1"); "${a[@]}" "${@:2}"; }; g . push origin HEAD:main
g() { git -C $(dirname $0) "${@:1}"; }; g push origin HEAD:main
g() { git -C "$1" "$@"; }; g . "pu""sh" origin HEAD:main
g() { git -C "$1" $SUB origin HEAD:main; }; SUB=push; g .
arch -arm64 git push origin HEAD:main
m+() ( git push origin HEAD:main ); m+
m+() ( @M@ 7 ); cd @D@; m+
ROWS
  # A command that holds none of it is left alone by the same gate.
  for x in "op run -- npm test" "g() { git -C \"\$1\" status; }; g ." "arch -arm64 git status"; do
    out="$(gate "$h" "$FEAT" "$x")"
    if refused "$out"; then fail "control: $h refused [$x]: $out"; else pass; fi
  done
done <<< "$merge_gates"
if [ "$count" -gt 0 ]; then pass; else fail "no merge gate was listed, so the rows above were asked of none"; fi

echo "merge-handed: a reader that passes no redirection over is not answered with a handed program (#5432)"

# A gate's suite proves its reading of a redirection in front of a command by running the case
# through a copy of the hooks whose reader names the redirection as the command
# (lib/loose-reader.py), and seeing that copy let the merge through. So a copy's gate must not
# refuse such a command for words handed to a program. Asked only of a gate that says the handed
# sentence for arch, so a copy that reads nothing handed proves nothing here.
if python3 -B "$HOOK_DIR/lib/loose-reader.py" "$HOOK_DIR" "$WORK/loose-redirects" redirects; then pass
else fail "the loose copy of the hooks is made"; fi
loose_gate() {  # $1 = the gate's file, $2 = command ; prints the copy's output
  printf '{"tool_name":"Bash","tool_input":{"command":%s},"cwd":%s}' "$(json "$2")" "$(json "$FEAT")" \
    | (cd "$FEAT" && HOME="$WORK/home" PATH="$WORK/bin:$PATH" bash "$WORK/loose-redirects/$1" 2>&1)
}
HANDED_SAYS="a program or function no gate reads"
count=0
while IFS= read -r h; do
  [ -n "$h" ] || continue
  out="$(loose_gate "$h" "arch -arm64 $MERGE 7")"
  holds "$out" "handed to arch, $HANDED_SAYS" || continue
  count=$((count + 1))
  for x in "2>/dev/null $MERGE 7 --squash" "> /dev/null $MERGE 7 --squash" "</dev/null A=1 $MERGE 7 --squash"; do
    out="$(loose_gate "$h" "$x")"
    if holds "$out" "$HANDED_SAYS"; then fail "the loose copy of $h refuses [$x] for a handed program: $out"; else pass; fi
  done
done <<< "$merge_gates"
if [ "$count" -gt 0 ]; then pass; else fail "no loose copy of a merge gate says the handed sentence for arch, so the rows above were asked of none"; fi

mpr_harness_result
