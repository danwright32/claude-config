#!/usr/bin/env bash
# Tests that a plain run of one of this repository's own suites is not read as a push, and that a
# script which is no such suite, or a suite whose push can be read, is judged as it always was
# (claude-config#4989).
#
# Run: bash payload/hooks/test-merge-push-route-suite-run.sh
#
# A suite builds throwaway repositories and pushes between them, each behind a folder its own
# variable names, so the reading of a script file's pushes (lib/merge-target.sh,
# mt__script_pushes) could place none of them and every merge gate refused the run. A suite is a
# file the repository's own runner runs: named test-*.sh, in a folder that holds a tracked
# test-*.sh, of a checkout that carries payload/hooks/run-all-tests.sh. The runner starts every
# such file with no gate reading it, so the run of one alone is held to the same.
#
# The pass is given only to a suite git itself keeps on this machine: its first line of code is
# the one line LOCAL holds below, and it names that variable nowhere else. Under it git refuses a
# push to an https, ssh or git address and still pushes to a folder. A suite without the line, or
# with it anywhere but first, is read as any script is. So is one the command does not run plainly
# (bash and its path, or the path alone where the file's first line names bash as the tracked
# suites do), one whose commands could put the variable aside (an env that empties the
# environment, an exec -c, an unset, export, declare, read or printf -v of a name the shell fills
# in, a sum that sets one), one that names a program for git to start in place of its own
# (receive-pack, whole or shortened, an ssh program), one that rewrites an address (insteadOf),
# hands git an include or says where git reads its settings in any
# words but GIT_CONFIG_GLOBAL=/dev/null and GIT_CONFIG_NOSYSTEM=1, one whose first line opens with
# #! and is spelled any other way than the tracked suites spell it, however the file is run, and
# one that holds a byte the shell and a search of the file read differently: the line then sets
# nothing, or nothing that lasts, or does not keep the push here.
#
# The forms below are the lines the refused suites push by, copied from them: each names the suite
# it is from. The rows ask the reader itself, then every merge gate the hooks block registers, in
# the world of lib/merge-push-route-harness.sh.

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
mpr_make_nopy
mpr_gates

# SU: a checkout that carries the runner and holds a tracked suite in two folders, standing on a
# branch with commits main lacks, so a push of it that can be read lands that branch.
SU="$WORK/su"; fresh su
mkdir -p "$SU/payload/hooks" "$SU/tests" "$SU/notes"
printf '#!/usr/bin/env bash\n' > "$SU/payload/hooks/run-all-tests.sh"
printf 'echo kept\n' > "$SU/payload/hooks/test-kept.sh"
printf 'echo kept\n' > "$SU/tests/test-kept.sh"
git -C "$SU" add payload tests && git -C "$SU" commit -q -m "the runner and a suite in two folders"
git -C "$SU" checkout -q -b feature
commit "$SU" feature.txt
# NR: the same with no runner in it.
NR="$WORK/nr"; fresh nr
mkdir -p "$NR/payload/hooks"
printf 'echo kept\n' > "$NR/payload/hooks/test-kept.sh"
git -C "$NR" add payload && git -C "$NR" commit -q -m "a suite and no runner"
git -C "$NR" checkout -q -b feature
commit "$NR" feature.txt
mkdir -p "$WORK/loose" "$WORK/bare"

# The line a suite keeps its pushes on this machine by, and a file written with it first.
LOCAL='export GIT_ALLOW_PROTOCOL=file'
kept_suite() {  # $1 = the file, stdin = its text after the line
  { printf '%s\n' "$LOCAL"; cat; } > "$1"; chmod +x "$1"
}

# The four forms the refused suites push by, each written to folder $1 under the name $2 gives it,
# and with $3 saying local, behind the line.
write_forms() {  # $1 = a folder, $2 = what stands in front of each file's name, $3 = local, or nothing
# payload/hooks/test-merge-when-ready-line.sh: the push its fixture makes, to a remote named by a variable.
script "$1/${2}dashc-form.sh" <<'EOF'
T="$(mktemp -d)"
RW="$T/work"; RB="$T/remote.git"
git init -q --bare -b main "$RB"
git init -q -b main "$RW"
git -C "$RW" commit -q --allow-empty -m base
git -C "$RW" branch -q feat/x
git -C "$RW" push -q "$RB" main feat/x
git -C "$RW" commit -q --allow-empty -m "a later push"; git -C "$RW" push -q "$RB" feat/x
EOF
# tests/test-payload-secret-scan.sh: a push that names nothing, in a clone a variable names.
script "$1/${2}origin-form.sh" <<'EOF'
OC2="$TMPROOT/outside/other"
git clone -q "$OB" "$OC2" 2>/dev/null
git -C "$OC2" add -A >/dev/null 2>&1
git -C "$OC2" -c user.name=t -c user.email=t@e commit -q -m other >/dev/null 2>&1
git -C "$OC2" push -q >/dev/null 2>&1
EOF
# payload/hooks/test-check-bundle-budget.sh and test-require-tests-before-push.sh: a push behind a
# cd to a folder under a variable, and behind a cd to a function's own argument.
script "$1/${2}cd-form.sh" <<'EOF'
make_repo() {
  local root; root=$(mktemp -d)
  git init -q --bare "$root/origin.git"
  git init -q -b main "$root/work"
  (
    cd "$root/work" || exit 1
    echo baseline > README.md
    git -c user.name=t -c user.email=t@t add README.md
    git -c user.name=t -c user.email=t@t commit -qm init
    git remote add origin "$root/origin.git"
    git push -qu origin main
  )
}
later() {
  (
    cd "$1" || exit 1
    git push -qu origin feat
  )
}
EOF
# payload/hooks/test-payload-write-gate.sh and tools/test-shipped-branches.sh: a function that
# runs git with its own arguments as the subcommand.
script "$1/${2}args-form.sh" <<'EOF'
GG(){ git -C "$1" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "${@:2}"; }
GG "$G/primary" symbolic-ref HEAD refs/heads/main
GG "$G/primary" commit -q -m seed
git_q() { git -C "$1" "${@:2}" >/dev/null 2>&1; }
git_q "$R" push -q origin main
EOF
[ "${3:-}" = local ] || return 0
local wf
for wf in dashc origin cd args; do kept_suite "$1/${2}$wf-form.sh.new" < "$1/${2}$wf-form.sh" && mv "$1/${2}$wf-form.sh.new" "$1/${2}$wf-form.sh"; done
}
FORMS="dashc origin cd args"
write_forms "$SU/payload/hooks" test- local
write_forms "$SU/tests" test- local
write_forms "$SU/payload/hooks" "" local
write_forms "$SU/notes" test- local
write_forms "$NR/payload/hooks" test- local
write_forms "$WORK/loose" test- local
# The same four with no line, and each as a suite of the checkout that carries the runner.
write_forms "$WORK/bare" test-
for f in $FORMS; do cp "$WORK/bare/test-$f-form.sh" "$SU/payload/hooks/test-$f-bare.sh"; done
BODY="$WORK/bare/test-dashc-form.sh"

echo "merge-push-route-suite-run: the world the rows read (#4989)"

# Asked of the commit, never by a listing of the fixture's files: the scanners gate takes a suite
# whose code lists a repository's files for a scan of this checkout and runs it at every push.
if [ -f "$SU/payload/hooks/run-all-tests.sh" ] && git -C "$SU" cat-file -e HEAD:payload/hooks/test-kept.sh 2>/dev/null \
  && git -C "$SU" cat-file -e HEAD:tests/test-kept.sh 2>/dev/null \
  && [ -z "$(git -C "$SU" ls-tree -r --name-only HEAD -- notes)" ] && [ ! -e "$NR/payload/hooks/run-all-tests.sh" ]; then pass
else fail "control: the checkout with a runner does not hold a tracked suite in payload/hooks and tests and none in notes, or the one without a runner has one"; fi
if [ "$(git -C "$SU" rev-list --count origin/main..feature)" -ge 1 ] && [ "$(git -C "$NR" rev-list --count origin/main..feature)" -ge 1 ]; then pass
else fail "control: the branch checked out holds nothing main lacks, so no push here could land anything"; fi
if cmp -s "$SU/payload/hooks/test-dashc-form.sh" "$SU/payload/hooks/dashc-form.sh" && cmp -s "$SU/payload/hooks/test-args-form.sh" "$NR/payload/hooks/test-args-form.sh"; then pass
else fail "control: a form is not the same text under each name and in each folder, so the rows that differ only by where it stands compare two texts"; fi
if [ "$(head -1 "$SU/payload/hooks/test-dashc-form.sh")" = "$LOCAL" ] && [ "$(tail -n +2 "$SU/payload/hooks/test-dashc-form.sh")" = "$(cat "$SU/payload/hooks/test-dashc-bare.sh")" ] \
  && ! grep -q 'GIT_ALLOW_PROTOCOL' "$SU/payload/hooks/test-dashc-bare.sh"; then pass
else fail "control: the suite with the line and the suite without it differ by more than the line, so the rows that set them apart compare two texts"; fi

echo "merge-push-route-suite-run: a suite's pushes in folders its variables name (#4989)"

for f in $FORMS; do
  nomerge "$SU" "bash payload/hooks/test-$f-form.sh" "a suite in payload/hooks that pushes by the $f form"
  nomerge "$SU" "bash tests/test-$f-form.sh" "a suite in tests that pushes by the $f form"
  nomerge "$WORK" "bash $SU/payload/hooks/test-$f-form.sh" "the $f form suite named by its whole path from another folder"
done
nomerge "$SU" "bash payload/hooks/test-dashc-form.sh > $WORK/out.txt 2>&1" "a suite run with its output kept in a file"
nomerge "$SU" 'bash payload/hooks/test-cd-form.sh 2>&1 | tail -5' "a suite run with its output piped into tail"
nomerge "$WORK" 'cd su && bash payload/hooks/test-origin-form.sh' "a suite run after a cd into its checkout"
# Run by its path alone, the file's first line says what runs it: the pass is for bash, named as the
# tracked suites name it.
BANG='#!/usr/bin/env bash'
banged() {  # $1 = the file, $2 = its first line, stdin = its text after that line
  { printf '%s\n' "$2"; cat; } > "$1"; chmod +x "$1"
}
banged "$SU/payload/hooks/test-by-path.sh" "$BANG" < "$SU/payload/hooks/test-args-form.sh"
nomerge "$SU" './payload/hooks/test-by-path.sh' "a suite run by its path, its first line naming bash through env,"
banged "$SU/payload/hooks/test-by-path-bin.sh" '#!/bin/bash' < "$SU/payload/hooks/test-args-form.sh"
nomerge "$SU" 'payload/hooks/test-by-path-bin.sh' "a suite run by its path, its first line naming /bin/bash,"
# A git -C written out as a folder beneath a cd a variable names is beneath that variable too.
kept_suite "$SU/payload/hooks/test-beneath.sh" <<'EOF'
T="$(mktemp -d)"
cd "$T" && git -C work push -q origin main
EOF
nomerge "$SU" 'bash payload/hooks/test-beneath.sh' "a suite whose push names a folder beneath a cd a variable names"

echo "merge-push-route-suite-run: the same text in a file that is no suite of the runner's (#4989)"

for f in dashc origin cd; do
  in_script "$SU" "bash payload/hooks/$f-form.sh" "$UNPLACED" "the $f form in a file not named as a suite,"
  in_script "$NR" "bash payload/hooks/test-$f-form.sh" "$UNPLACED" "the $f form in a checkout that carries no runner,"
  in_script "$SU" "bash notes/test-$f-form.sh" "$UNPLACED" "the $f form in a folder that holds no tracked suite,"
  in_script "$SU" "bash $WORK/loose/test-$f-form.sh" "$UNPLACED" "the $f form in a file outside every repository,"
done
BRACED='a subcommand of git written with a brace'
in_script "$SU" 'bash payload/hooks/args-form.sh' "$BRACED" "the args form in a file not named as a suite,"
in_script "$NR" 'bash payload/hooks/test-args-form.sh' "$BRACED" "the args form in a checkout that carries no runner,"
in_script "$SU" 'bash notes/test-args-form.sh' "$BRACED" "the args form in a folder that holds no tracked suite,"
in_script "$SU" "bash $WORK/loose/test-args-form.sh" "$BRACED" "the args form in a file outside every repository,"

echo "merge-push-route-suite-run: a suite whose push can be read, or cannot be for another reason (#4989)"

script "$SU/payload/hooks/test-lands.sh" <<'EOF'
echo landing
git push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-lands.sh' 'feature' "a suite without the line that pushes the branch checked out to main,"
script "$SU/payload/hooks/test-lands-dashc.sh" <<EOF
git -C $SU push origin feature:main
EOF
in_script "$WORK" "bash $SU/payload/hooks/test-lands-dashc.sh" 'feature' "a suite without the line that pushes a branch to main by git -C to a folder written out,"
# Behind the line the same pushes are refused as any push with a command in front of it is.
kept_suite "$SU/payload/hooks/test-lands-kept.sh" <<'EOF'
echo landing
git push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-lands-kept.sh' 'a push that can reach main' "a suite that pushes the branch checked out to main,"
kept_suite "$SU/payload/hooks/test-lands-dashc-kept.sh" <<EOF
git -C $SU push origin feature:main
EOF
in_script "$WORK" "bash $SU/payload/hooks/test-lands-dashc-kept.sh" 'a push that can reach main' "a suite that pushes a branch to main by git -C to a folder written out,"
kept_suite "$SU/payload/hooks/test-lands-under-cd.sh" <<EOF
T="\$(mktemp -d)"
cd "\$T" && git -C $SU push origin feature:main
EOF
in_script "$WORK" "bash $SU/payload/hooks/test-lands-under-cd.sh" 'a push that can reach main' "a suite that pushes a branch to main by git -C to a folder written out, after a cd a variable names,"
script "$SU/payload/hooks/test-own-name.sh" <<'EOF'
git push -u origin HEAD
EOF
nomerge "$SU" 'bash payload/hooks/test-own-name.sh' "control: a suite without the line that pushes the branch checked out to its own name"
# Behind the line the same push has a command in front of it that the reading does not know, as in
# any script, so the line buys a push that can be placed nothing.
kept_suite "$SU/payload/hooks/test-own-name-kept.sh" <<'EOF'
git push -u origin HEAD
EOF
in_script "$SU" 'bash payload/hooks/test-own-name-kept.sh' 'not of the harmless set' "a suite with the line that pushes the branch checked out to its own name,"
kept_suite "$SU/payload/hooks/test-mixed.sh" <<'EOF'
T="$(mktemp -d)"
git -C "$T/work" push -q origin main
git push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-mixed.sh' "$UNPLACED" "a suite that pushes to main in its own checkout beside a push in a folder a variable names,"
kept_suite "$SU/payload/hooks/test-subst.sh" <<'EOF'
git -C "$(git rev-parse --show-toplevel)" push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-subst.sh' "$UNPLACED" "a suite whose push names its folder by a command it runs,"
kept_suite "$SU/payload/hooks/test-subst-cd.sh" <<'EOF'
cd "$(git rev-parse --show-toplevel)" && git push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-subst-cd.sh' "$UNPLACED" "a suite whose push stands behind a cd to what a command prints,"
kept_suite "$SU/payload/hooks/test-subst-tick.sh" <<'EOF'
git -C "`pwd`" push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-subst-tick.sh' "$UNPLACED" "a suite whose push names its folder by a command in backquotes,"
# A folder under a name the shell itself sets was there before the suite ran, and so was the
# folder the suite's own file stands in.
for n in HOME PWD OLDPWD; do
  printf '%s\ngit -C "$%s/su" push origin HEAD:main\n' "$LOCAL" "$n" > "$SU/payload/hooks/test-shell-name.sh"
  in_script "$SU" 'bash payload/hooks/test-shell-name.sh' "$UNPLACED" "a suite whose push names a folder under $n by git -C,"
  printf '%s\ncd "${%s}" && git push origin HEAD:main\n' "$LOCAL" "$n" > "$SU/payload/hooks/test-shell-name.sh"
  in_script "$SU" 'bash payload/hooks/test-shell-name.sh' "$UNPLACED" "a suite whose push stands behind a cd to $n written in braces,"
done
kept_suite "$SU/payload/hooks/test-own-folder.sh" <<'EOF'
cd "${BASH_SOURCE%/*}/../.." && git push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-own-folder.sh' "$UNPLACED" "a suite whose push stands behind a cd worked out from BASH_SOURCE,"
kept_suite "$SU/payload/hooks/test-own-folder-zero.sh" <<'EOF'
git -C "${0%/*}/../.." push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-own-folder-zero.sh' "$UNPLACED" "a suite whose push names a folder worked out from its own name,"
kept_suite "$SU/payload/hooks/test-under-written.sh" <<EOF
sub=payload
cd $SU
cd "\$sub" && git push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-under-written.sh' "$UNPLACED" "a suite whose push stands behind a cd a variable names beneath a folder written out,"
kept_suite "$SU/payload/hooks/test-under-written-dashc.sh" <<EOF
sub=payload
git -C "$SU/\$sub" push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-under-written-dashc.sh' "$UNPLACED" "a suite whose push names by git -C a folder a variable names beneath one written out,"
kept_suite "$SU/payload/hooks/test-gone.sh" <<EOF
cd $WORK/no-such-folder
git push origin feature:main
EOF
in_script "$SU" 'bash payload/hooks/test-gone.sh' "$UNPLACED" "a suite whose push stands behind a cd to a folder written out that is not there,"
kept_suite "$SU/payload/hooks/test-two.sh" <<EOF
git -C $SU push origin feature
git -C $NR push origin feature:main
EOF
in_script "$SU" 'bash payload/hooks/test-two.sh' "$UNPLACED" "a suite that pushes in two repositories written out,"
kept_suite "$SU/payload/hooks/test-pair.sh" <<'EOF'
git {push,origin,feature:main}
EOF
in_script "$SU" 'bash payload/hooks/test-pair.sh' "$BRACED" "a suite whose push is made by a pair of braces the shell expands,"
kept_suite "$SU/payload/hooks/test-pair-after.sh" <<'EOF'
git "${x}"{push,} origin feature:main
EOF
in_script "$SU" 'bash payload/hooks/test-pair-after.sh' 'cannot be read' "a suite whose subcommand of git is a variable and a pair of braces,"
kept_suite "$SU/payload/hooks/test-trap.sh" <<'EOF'
T="$(mktemp -d)"
trap 'git push origin HEAD:main' EXIT
git -C "$T/work" push -q origin main
EOF
in_script "$SU" 'bash payload/hooks/test-trap.sh' 'inside a trap' "a suite whose push to main is written inside a trap,"
kept_suite "$SU/payload/hooks/test-gitdir.sh" <<EOF
GIT_DIR=$SU/.git git push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-gitdir.sh' 'GIT_DIR' "a suite whose push names its repository by GIT_DIR,"
# The word is put together here, so no line of this file is the command it tests.
printf 'gh pr %s 7 --squash\n' "mer""ge" > "$SU/payload/hooks/test-merges.sh"
if mt_runs_merge 'bash payload/hooks/test-merges.sh' "$SU" && holds "$MT_ROUTE_WHY" "merges a pull request"; then pass
else fail "a suite that merges a pull request was not read as a merge inside a script: $MT_ROUTE_WHY"; fi

echo "merge-push-route-suite-run: a suite git does not keep on this machine (#4989)"

for f in dashc origin cd; do
  in_script "$SU" "bash payload/hooks/test-$f-bare.sh" "$UNPLACED" "the $f form in a suite without the line,"
done
in_script "$SU" 'bash payload/hooks/test-args-bare.sh' "$BRACED" "the args form in a suite without the line,"
# The line counts only as the first line of code: comments and blank lines may stand before it.
{ printf '#!/usr/bin/env bash\n# What the suite tests.\n\n   # and a comment set in\n%s\nset -uo pipefail\n' "$LOCAL"; cat "$BODY"; } > "$SU/payload/hooks/test-line-under-header.sh"
nomerge "$SU" 'bash payload/hooks/test-line-under-header.sh' "a suite whose line stands under its header of comments"
# Anywhere else it may stand in a function or a condition, or after a push, and nothing here reads
# which.
{ cat "$BODY"; printf '%s\n' "$LOCAL"; } > "$SU/payload/hooks/test-line-late.sh"
in_script "$SU" 'bash payload/hooks/test-line-late.sh' "$UNPLACED" "a suite that sets the variable after its pushes,"
{ printf 'set -uo pipefail\n%s\n' "$LOCAL"; cat "$BODY"; } > "$SU/payload/hooks/test-line-second.sh"
in_script "$SU" 'bash payload/hooks/test-line-second.sh' "$UNPLACED" "a suite that sets the variable on its second line of code,"
{ printf 'keep() {\n%s\n}\nkeep\n' "$LOCAL"; cat "$BODY"; } > "$SU/payload/hooks/test-line-in-function.sh"
in_script "$SU" 'bash payload/hooks/test-line-in-function.sh' "$UNPLACED" "a suite that sets the variable inside a function,"
{ printf 'if [ -n "${CI:-}" ]; then\n%s\nfi\n' "$LOCAL"; cat "$BODY"; } > "$SU/payload/hooks/test-line-in-condition.sh"
in_script "$SU" 'bash payload/hooks/test-line-in-condition.sh' "$UNPLACED" "a suite that sets the variable inside a condition,"
# One naming of the variable leaves no line to set it again, unset it, or set it for one push.
{ printf '%s\n' "$LOCAL"; cat "$BODY"; printf 'unset GIT_ALLOW_PROTOCOL\n'; } > "$SU/payload/hooks/test-line-unset.sh"
in_script "$SU" 'bash payload/hooks/test-line-unset.sh' "$UNPLACED" "a suite that unsets the variable later,"
{ printf '%s\nGIT_ALLOW_PROTOCOL=file:https\n' "$LOCAL"; cat "$BODY"; } > "$SU/payload/hooks/test-line-set-again.sh"
in_script "$SU" 'bash payload/hooks/test-line-set-again.sh' "$UNPLACED" "a suite that sets the variable again,"
{ printf '%s\n# GIT_ALLOW_PROTOCOL keeps the pushes here.\n' "$LOCAL"; cat "$BODY"; } > "$SU/payload/hooks/test-line-in-comment.sh"
in_script "$SU" 'bash payload/hooks/test-line-in-comment.sh' "$UNPLACED" "a suite that names the variable again in a comment,"
kept_suite "$SU/payload/hooks/test-push-own-setting.sh" <<'EOF'
T="$(mktemp -d)"
GIT_ALLOW_PROTOCOL=file:https git -C "$T/work" push -q origin main
EOF
in_script "$SU" 'bash payload/hooks/test-push-own-setting.sh' "$UNPLACED" "a suite whose push sets the variable for itself,"
# Another spelling of the line is not the line.
spelled=0
while IFS= read -r spelling; do
  spelled=$((spelled + 1))
  { printf '%s\n' "$spelling"; cat "$BODY"; } > "$SU/payload/hooks/test-line-spelled-$spelled.sh"
  in_script "$SU" "bash payload/hooks/test-line-spelled-$spelled.sh" "$UNPLACED" "a suite whose first line of code is [$spelling],"
done <<'EOF'
export GIT_ALLOW_PROTOCOL=file:https
export GIT_ALLOW_PROTOCOL="file"
GIT_ALLOW_PROTOCOL=file; export GIT_ALLOW_PROTOCOL
export GIT_ALLOW_PROTOCOL=file # kept on this machine
  export GIT_ALLOW_PROTOCOL=file
export GIT_ALLOW_PROTOCOL=
EOF
if [ "$spelled" -eq 6 ]; then pass; else fail "control: $spelled spellings of the line were asked about, not 6"; fi
# A push whose own words could put the variable aside.
kept_suite "$SU/payload/hooks/test-push-protocol-option.sh" <<'EOF'
T="$(mktemp -d)"
git -C "$T/work" -c protocol.allow=always push -q origin main
EOF
in_script "$SU" 'bash payload/hooks/test-push-protocol-option.sh' "$UNPLACED" "a suite whose push names a protocol setting,"
kept_suite "$SU/payload/hooks/test-push-empty-env.sh" <<'EOF'
T="$(mktemp -d)"
env -i git -C "$T/work" push -q origin main
EOF
in_script "$SU" 'bash payload/hooks/test-push-empty-env.sh' "$UNPLACED" "a suite whose push runs under an emptied environment,"
kept_suite "$SU/payload/hooks/test-push-empty-env-path.sh" <<'EOF'
T="$(mktemp -d)"
/usr/bin/env -i PATH="$PATH" git -C "$T/work" push -q origin main
EOF
in_script "$SU" 'bash payload/hooks/test-push-empty-env-path.sh' "$UNPLACED" "a suite whose push runs under env by its path, emptied,"
kept_suite "$SU/payload/hooks/test-args-empty-env.sh" <<'EOF'
GG(){ env -i git -C "$1" "${@:2}"; }
GG "$R" push -q origin main
EOF
in_script "$SU" 'bash payload/hooks/test-args-empty-env.sh' "$BRACED" "a suite whose function runs git under an emptied environment,"
kept_suite "$SU/payload/hooks/test-args-protocol-option.sh" <<'EOF'
GG(){ git -C "$1" -c protocol.https.allow=always "${@:2}"; }
GG "$R" push -q origin main
EOF
in_script "$SU" 'bash payload/hooks/test-args-protocol-option.sh' "$BRACED" "a suite whose function runs git with a protocol setting,"
# control: an env that empties nothing, and a push that names no setting, leave the pass.
kept_suite "$SU/payload/hooks/test-push-env-kept.sh" <<'EOF'
T="$(mktemp -d)"
env GIT_AUTHOR_NAME=t git -C "$T/work" push -q origin main
EOF
nomerge "$SU" 'bash payload/hooks/test-push-env-kept.sh' "control: a suite whose push runs under an env that only adds a name"

echo "merge-push-route-suite-run: the refusal names the line where the line alone is what a suite lacks (#4989)"

LINE_SAYS='its first line of code is export GIT_ALLOW_PROTOCOL=file'
LINE_WHERE='before any push, at top level'
SAID=""
sentence() {  # $1 = repository, $2 = command ; the refusal's sentence into SAID, nothing where there is none
  SAID=""
  if mt_is_pr_merge "$2" "$1" && mt_runs_merge "$2" "$1" && mt_api_merge_untold "$2"; then SAID="$MT_API_WHY"; fi
}
told_line() {  # $1 = repository, $2 = command, $3 = what
  sentence "$1" "$2"
  if holds "$SAID" "$LINE_SAYS" && holds "$SAID" "$LINE_WHERE"; then pass
  else fail "$3 is not told the line its run needs: [$SAID]"; fi
}
not_told_line() {  # the same ; refused, in a sentence that names no such line
  sentence "$1" "$2"
  if [ -n "$SAID" ] && ! holds "$SAID" 'GIT_ALLOW_PROTOCOL'; then pass
  else fail "$3 is not refused, or is told of a line that would not let it run: [$SAID]"; fi
}
for f in dashc origin cd args; do
  told_line "$SU" "bash payload/hooks/test-$f-bare.sh" "the $f form in a suite without the line"
done
told_line "$SU" 'bash payload/hooks/test-line-late.sh' "a suite that sets the variable after its pushes"
told_line "$SU" 'bash payload/hooks/test-line-in-function.sh' "a suite that sets the variable inside a function"
told_line "$SU" 'bash payload/hooks/test-line-set-again.sh' "a suite that sets the variable again"
told_line "$SU" 'bash payload/hooks/test-line-spelled-1.sh' "a suite whose line is spelled another way"
# A file that is no suite, and a push typed as a command, would not run for the line.
cp "$BODY" "$SU/payload/hooks/dashc-bare.sh"
not_told_line "$SU" 'bash payload/hooks/dashc-bare.sh' "a file not named as a suite, without the line,"
not_told_line "$SU" "bash $WORK/bare/test-dashc-form.sh" "a file outside every repository, without the line,"
not_told_line "$SU" "bash $WORK/bare/test-args-form.sh" "the args form in a file outside every repository, without the line,"
not_told_line "$NR" 'bash payload/hooks/test-dashc-form.sh' "a file in a checkout that carries no runner"
not_told_line "$SU" 'git -C "$X" push origin HEAD:main' "a push typed with git -C to a variable"
# Nor would a suite refused for something the line does not lift, with the line or without it.
not_told_line "$SU" 'bash payload/hooks/test-mixed.sh' "a suite with the line and one push that can be read"
not_told_line "$SU" 'bash payload/hooks/test-push-empty-env.sh' "a suite with the line whose push runs under an emptied environment"
not_told_line "$SU" 'bash payload/hooks/test-lands.sh' "a suite without the line whose push can be read"
script "$SU/payload/hooks/test-mixed-bare.sh" <<'EOF'
T="$(mktemp -d)"
git -C "$T/work" push -q origin main
git push origin HEAD:main
EOF
not_told_line "$SU" 'bash payload/hooks/test-mixed-bare.sh' "a suite without the line and with one push that can be read"
script "$SU/payload/hooks/test-empty-env-bare.sh" <<'EOF'
T="$(mktemp -d)"
env -i git -C "$T/work" push -q origin main
EOF
not_told_line "$SU" 'bash payload/hooks/test-empty-env-bare.sh' "a suite without the line whose push runs under an emptied environment"
script "$SU/payload/hooks/test-args-empty-env-bare.sh" <<'EOF'
GG(){ env -i git -C "$1" "${@:2}"; }
GG "$R" push -q origin main
EOF
not_told_line "$SU" 'bash payload/hooks/test-args-empty-env-bare.sh' "a suite without the line whose function runs git under an emptied environment"
script "$SU/payload/hooks/test-subst-bare.sh" <<'EOF'
git -C "$(git rev-parse --show-toplevel)" push origin HEAD:main
EOF
not_told_line "$SU" 'bash payload/hooks/test-subst-bare.sh' "a suite without the line whose push names its folder by a command it runs"

echo "merge-push-route-suite-run: a suite whose commands could put the variable aside (#4989)"

# What each suite below pushes from, a throwaway repository under a folder a variable names, and
# the push it ends with, to an address on no machine: behind the line alone git refuses that push
# before it starts anything, and with the variable put aside git makes it.
FIX='T="$(mktemp -d)"
git init -q --bare -b main "$T/r.git"; git init -q -b main "$T/w"
git -C "$T/w" commit -q --allow-empty -m base
git -C "$T/w" push -q "$T/r.git" main'
FAR='git -C "$T/w" push https://127.0.0.1:9/x.git main'
ASIDE_SAYS='does not let its run through while the file holds'
RUN_SAYS='where the command runs it plainly'
kept_back() {  # $1 = repository, $2 = command, $3 = what, $4 = session directory ; refused, and not told the line would let it run
  local dir="${4:-$1}"
  MT_API_WHY=""
  if mt_is_pr_merge "$2" "$dir" && mt_runs_merge "$2" "$dir" && mt_api_merge_untold "$2"; then
    if holds "$MT_API_WHY" "$LINE_SAYS"; then fail "$3 is told of a line it already has: [$MT_API_WHY]"; else pass; fi
  else fail "$3 was let through, and nothing keeps its pushes on this machine: $2"; fi
}
aside() {  # $1 = a name for the file, $2 = what the suite does, stdin = its lines after the fixture's
  { printf '%s\n' "$FIX"; cat; } | kept_suite "$SU/payload/hooks/test-aside-$1.sh"
  kept_back "$SU" "bash payload/hooks/test-aside-$1.sh" "a suite with the line that $2"
}
aside_far() {  # the same, with the push to the far address after its lines
  local lines; lines="$(cat)"
  aside "$1" "$2" <<< "$lines"$'\n'"$FAR"
}
kept_suite "$SU/payload/hooks/test-aside-none.sh" <<< "$FIX"
nomerge "$SU" 'bash payload/hooks/test-aside-none.sh' "control: the fixture every suite below starts from, behind the line,"
# The name the shell reads is not the name the file spells.
aside_far quotes "unsets the variable, its name split by a pair of quotes," <<'EOF'
unset GIT_AL""LOW_PROTOCOL
EOF
aside_far continued "unsets the variable, its name split over a line's end," <<'EOF'
unset GIT_AL\
LOW_PROTOCOL
EOF
aside_far loop "unsets every GIT_ name in a loop" <<'EOF'
for v in "${!GIT_@}"; do unset "$v"; done
EOF
aside_far unset-braces "unsets names a pair of braces builds" <<'EOF'
unset GIT_AL{LOW_PROTOCOL,SO}
EOF
aside unexport "takes a name a command prints out of the environment" <<EOF
( export -n \$(compgen -e | grep ALLOW); $FAR )
EOF
aside_far declare "takes a built name out of the environment with declare" <<'EOF'
n=GIT_AL
declare +x "${n}LOW_PROTOCOL"
EOF
aside_far export-built "exports a built name with another value" <<'EOF'
n=GIT_AL
export "${n}LOW_PROTOCOL=file:https"
EOF
aside_far read-built "reads another value into a built name" <<'EOF'
n=GIT_AL
read -r "${n}LOW_PROTOCOL" <<< file:https
EOF
aside_far printf-built "prints another value into a built name" <<'EOF'
n=GIT_AL
printf -v "${n}LOW_PROTOCOL" '%s' file:https
EOF
aside_far trap "unsets the variable in a trap" <<'EOF'
trap 'unset GIT_AL""LOW_PROTOCOL' DEBUG
EOF
# An emptied environment, anywhere in the file and however it reaches the push.
aside exec "pushes under exec -c" <<'EOF'
(exec -c git -C "$T/w" push https://127.0.0.1:9/x.git main)
EOF
aside helper "hands its push to a function that empties the environment" <<'EOF'
clean() { env -i PATH="$PATH" HOME="$T/home" "$@"; }
clean git -C "$T/w" push https://127.0.0.1:9/x.git main
EOF
aside handed "hands env -i and its push to a function" <<'EOF'
run() { "$@"; }
run env -i PATH="$PATH" git -C "$T/w" push https://127.0.0.1:9/x.git main
EOF
aside bash-c "pushes inside a bash -c under env -i" <<'EOF'
env -i PATH="$PATH" bash -c 'git -C "$1" push https://127.0.0.1:9/x.git main' _ "$T/w"
EOF
aside sh-c "pushes inside an sh -c under env -i, behind a cd," <<'EOF'
env -i PATH="$PATH" sh -c "cd $T/w && git push https://127.0.0.1:9/x.git main"
EOF
aside env-u "pushes under env -u of a built name" <<'EOF'
n=GIT_AL
env -u "${n}LOW_PROTOCOL" git -C "$T/w" push https://127.0.0.1:9/x.git main
EOF
aside env-quoted "pushes under env -i with env in quotes" <<'EOF'
"env" -i PATH="$PATH" git -C "$T/w" push https://127.0.0.1:9/x.git main
EOF
aside env-backslash "pushes under env -i with env behind a backslash" <<'EOF'
\env -i PATH="$PATH" git -C "$T/w" push https://127.0.0.1:9/x.git main
EOF
aside env-split "pushes under env -S with -i inside its string" <<'EOF'
env -S "-i PATH=/usr/bin:/bin" git -C "$T/w" push https://127.0.0.1:9/x.git main
EOF
aside env-named "pushes under env -i with env named by a variable" <<'EOF'
E=env
$E -i PATH="$PATH" git -C "$T/w" push https://127.0.0.1:9/x.git main
EOF
aside env-array "pushes under env -i kept in an array" <<'EOF'
runner=(env -i PATH="$PATH")
"${runner[@]}" git -C "$T/w" push https://127.0.0.1:9/x.git main
EOF
aside env-options "pushes under an env whose options a function's arguments hold" <<'EOF'
under() { env "$@"; }
under -i PATH="$PATH" git -C "$T/w" push https://127.0.0.1:9/x.git main
EOF
aside env-pair "pushes under an env handed a built name and a value" <<'EOF'
n=GIT_AL
env -- "${n}LOW_PROTOCOL=file:https" git -C "$T/w" push https://127.0.0.1:9/x.git main
EOF
kept_suite "$SU/payload/hooks/test-aside-args.sh" <<'EOF'
git_q() { git -C "$1" "${@:2}" >/dev/null 2>&1; }
clean() { env -i PATH="$PATH" "$@"; }
unset GIT_AL""LOW_PROTOCOL
git_q "$R" push -q https://127.0.0.1:9/x.git main
EOF
kept_back "$SU" 'bash payload/hooks/test-aside-args.sh' "a suite with the line that pushes by the args form and unsets the variable by a split name"
kept_suite "$SU/payload/hooks/test-aside-args-bash-c.sh" <<'EOF'
git_q() { git -C "$1" "${@:2}" >/dev/null 2>&1; }
env -i PATH="$PATH" bash -c 'git -C "$1" "${@:2}"' _ "$R" push -q https://127.0.0.1:9/x.git main
EOF
kept_back "$SU" 'bash payload/hooks/test-aside-args-bash-c.sh' "a suite with the line whose args form runs inside a bash -c under env -i"
# A NUL byte in a name is dropped by the shell as it reads the file.
{ printf '%s\n%s\n' "$LOCAL" "$FIX"; printf 'unset GIT_AL\0LOW_PROTOCOL\n%s\n' "$FAR"; } > "$SU/payload/hooks/test-aside-nul.sh"
kept_back "$SU" 'bash payload/hooks/test-aside-nul.sh' "a suite with the line that unsets the variable, a NUL byte inside its name,"
# The refusal says what the file holds, where that alone is what stands between the suite and its run.
sentence "$SU" 'bash payload/hooks/test-aside-helper.sh'
if holds "$SAID" "$ASIDE_SAYS" && holds "$SAID" 'an env '; then pass
else fail "a suite with the line and an env -i in a function is not told what its file holds: [$SAID]"; fi
sentence "$SU" 'bash payload/hooks/test-aside-loop.sh'
if holds "$SAID" "$ASIDE_SAYS" && holds "$SAID" 'an unset '; then pass
else fail "a suite with the line and an unset of a built name is not told what its file holds: [$SAID]"; fi
# control: the same commands written so they can be read as leaving the variable alone.
aside_ok() {  # $1 = a name for the file, $2 = what, stdin = its lines after the fixture's
  { printf '%s\n' "$FIX"; cat; } | kept_suite "$SU/payload/hooks/test-plain-$1.sh"
  nomerge "$SU" "bash payload/hooks/test-plain-$1.sh" "control: a suite with the line that $2"
}
aside_ok env "runs commands under an env that adds names, drops plain ones, or closes its options" <<'EOF'
keep() { env -u CLAUDE_DETACHED_RUN TMPDIR="$T/tmp" "$@"; }
quiet() { env -u PYTHONDONTWRITEBYTECODE -u PYTHONPYCACHEPREFIX -- "$@"; }
sync() { env -- "${SENV[@]}" HOME="$T/home" bash "$SCRIPT" "$@" 2>&1; }
keep git -C "$T/w" status
env HOME="$T/home" "$@" git -C "$T/w" log --oneline
/usr/bin/env PATH="$T/bin:$PATH" git -C "$T/w" push -q "$T/r.git" main
EOF
aside_ok builtins "unsets, exports, reads and prints into plain names, and names a process with exec -a" <<'EOF'
unset CLAUDE_HOME GIT_DIR
unset -v a b
export -f later 2>/dev/null
export -n CLAUDE_HOME
local_copy() { local x="$1" y; read -r y <<< "$x"; printf -v out '%s' "$y"; }
( exec -a "claude-sync watch" sleep 0 ) &
exec 3>&1
trap 'rm -rf "$T"' EXIT
for m in unset 0; do [ "$m" = unset ] || continue; done
while IFS= read -r line; do echo "$line"; done < "$T/list"
EOF
# Text the shell builds and hands to eval is not read, and a suite that uses eval keeps its pass
# (claude-config#4989): what such an eval could do, the runner's unread run of the file can.
aside_ok eval "runs text the shell builds through eval" <<'EOF'
cmd='git -C "$T/w" status'
eval "$cmd"
EOF

echo "merge-push-route-suite-run: a name the shell fills in part of (#4989)"

# The refusal says what the file holds, so each row below hangs on its own rule.
aside_for() {  # $1 = a name for the file, $2 = what the suite does, $3 = what the refusal says its file holds, stdin = its lines
  aside "$1" "$2"
  if holds "$MT_API_WHY" "$ASIDE_SAYS" && holds "$MT_API_WHY" "$3"; then pass
  else fail "a suite with the line that $2 is not told its file holds $3: [$MT_API_WHY]"; fi
}
aside_far_for() {  # the same, with the push to the far address after its lines
  local lines; lines="$(cat)"
  aside_for "$1" "$2" "$3" <<< "$lines"$'\n'"$FAR"
}
# The part filled in can stand anywhere in the name.
aside_far_for mid-export "exports a name whose end the shell fills in" 'an export of a name the shell fills in' <<'EOF'
x=LOW_PROTOCOL
export GIT_AL$x=file:https
EOF
aside_far_for mid-braces "exports names a pair of braces builds from their sixth letter on" 'an export of a name the shell fills in' <<'EOF'
export GIT_AL{LOW_PROTOCOL,SO}=file:https
EOF
aside_far_for mid-unexport "takes a name whose end the shell fills in out of the environment" 'an export of a name the shell fills in' <<'EOF'
x=LOW_PROTOCOL
export -n GIT_AL$x
EOF
aside_far_for mid-declare "takes such a name out of the environment with declare" 'a declare of a name the shell fills in' <<'EOF'
x=LOW_PROTOCOL
declare +x GIT_AL$x
EOF
aside_far_for mid-typeset "takes such a name out of the environment with typeset" 'a typeset of a name the shell fills in' <<'EOF'
x=LOW_PROTOCOL
typeset +x "GIT_AL$x"
EOF
aside_far_for mid-read "reads another value into such a name" 'a read into a name the shell fills in' <<'EOF'
x=LOW_PROTOCOL
read -r GIT_AL$x <<< file:https
EOF
aside_far_for mid-printf "prints another value into such a name" 'a printf -v into a name the shell fills in' <<'EOF'
x=LOW_PROTOCOL
printf -v GIT_AL$x '%s' file:https
EOF
aside_far_for mid-printf-joined "prints another value into such a name, the name joined to -v," 'a printf -v into a name the shell fills in' <<'EOF'
x=LOW_PROTOCOL
printf -vGIT_AL$x '%s' file:https
EOF
aside_for mid-env "pushes under an env handed such a name and a value" 'an env handed a NAME=value whose name the shell fills in' <<'EOF'
x=LOW_PROTOCOL
env GIT_AL$x=file:https git -C "$T/w" push https://127.0.0.1:9/x.git main
EOF
# A built name with no value: an array is not exported, and a local hides the variable from the
# commands of its function.
aside_far_for bare-array "declares a built name an array" 'a declare of a name the shell fills in' <<'EOF'
n=GIT_AL
declare -a "${n}LOW_PROTOCOL"
EOF
aside_for bare-local "pushes inside a function that declares a built name local" 'a local of a name the shell fills in' <<'EOF'
n=GIT_AL
far() { local "${n}LOW_PROTOCOL"; git -C "$T/w" push https://127.0.0.1:9/x.git main; }
far
EOF
aside_for bare-local-behind "declares such a name local behind a sum the shell works out" 'a local of a name the shell fills in' <<'EOF'
x=LOW_PROTOCOL
far() { local at=$(( $(date +%s) - $1 )) GIT_AL$x; git -C $T/w push https://127.0.0.1:9/x.git main; }
far 1
EOF
aside_far_for bare-fake-array "declares a built name an array behind a quoted word that opens no array" 'a declare of a name the shell fills in' <<'EOF'
n=GIT_AL
declare "A=(" -a "${n}LOW_PROTOCOL"
EOF
aside_for bare-fake-span "declares such a name local behind a bracket that closes nothing" 'a local of a name the shell fills in' <<'EOF'
x=LOW_PROTOCOL
far() { local a=$(echo ${y%(}) GIT_AL$x; git -C $T/w push https://127.0.0.1:9/x.git main; }
far
EOF
aside_far_for fake-span "exports a built name behind a quoted word that opens no substitution" 'an export of a name the shell fills in' <<'EOF'
n=GIT_AL
export 'A=$(' "${n}LOW_PROTOCOL=file:https" ')'
EOF
aside_far_for mapfile "reads lines into a built name" 'a mapfile into a name the shell fills in' <<'EOF'
n=GIT_AL
mapfile -t "${n}LOW_PROTOCOL" < /dev/null
EOF
aside_far_for getopts "reads an option into a built name" 'a getopts into a name the shell fills in' <<'EOF'
n=GIT_AL
getopts a "${n}LOW_PROTOCOL" -a
EOF
# An env kept in a variable by another spelling.
aside_for array-append "pushes under env -i appended to an array" 'a variable set to env or exec' <<'EOF'
CMD=()
CMD+=(env -i PATH="$PATH")
"${CMD[@]}" git -C "$T/w" push https://127.0.0.1:9/x.git main
EOF
aside_for default-env "pushes under env -i named by a variable's default" 'a variable set to env or exec' <<'EOF'
: "${E:=env}"
$E -i PATH="$PATH" git -C "$T/w" push https://127.0.0.1:9/x.git main
EOF
# The variable's first nine letters on any line but the first.
aside_far_for second-naming "exports a name that opens with the variable's first nine letters" 'a second line that names GIT_ALLOW' <<'EOF'
P=PROTOCOL
export GIT_ALLOW_$P=file:https
EOF
aside_far_for second-naming-comment "names those nine letters again in a comment" 'a second line that names GIT_ALLOW' <<'EOF'
# GIT_ALLOW and what follows it is set on the first line.
EOF
aside_far_for second-naming-split "names those nine letters again, split by a pair of quotes," 'a second command that names GIT_ALLOW' <<'EOF'
: GIT_AL""LOW_ANYTHING
EOF
# Settings handed to git through its environment, which no gate reads.
aside_far_for settings-count "hands git settings in front of a command" 'GIT_CONFIG_COUNT' <<'EOF'
GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=a.b GIT_CONFIG_VALUE_0=c git -C "$T/w" status
EOF
aside_far_for settings-parameters "exports settings for git" 'GIT_CONFIG_PARAMETERS' <<'EOF'
export GIT_CONFIG_PARAMETERS="'a.b=c'"
EOF
# Where git reads its settings: a file no gate reads can hold a rewrite or name a program, so the
# only words let through are the two that say git reads none of the person's or the system's.
SET_SAYS='which can hand git settings nothing here reads'
aside_far_for settings-global "points git at a settings file of its own" "$SET_SAYS" <<'EOF'
export GIT_CONFIG_GLOBAL="$T/gitconfig"
EOF
aside_far_for settings-global-front "points git at a settings file in front of one command" "$SET_SAYS" <<'EOF'
GIT_CONFIG_GLOBAL="$T/gitconfig" git -C "$T/w" status
EOF
aside_far_for settings-global-tail "sets the settings file to /dev/null and more behind it" "$SET_SAYS" <<'EOF'
x=/../gitconfig
export GIT_CONFIG_GLOBAL=/dev/null$x
EOF
aside_far_for settings-nosystem "says git does read the system's settings" "$SET_SAYS" <<'EOF'
export GIT_CONFIG_NOSYSTEM=0
EOF
aside_far_for settings-system "points git at a system settings file of its own" "$SET_SAYS" <<'EOF'
export GIT_CONFIG_SYSTEM="$T/system"
EOF
aside_far_for settings-plain "sets GIT_CONFIG itself" "$SET_SAYS" <<'EOF'
export GIT_CONFIG="$T/gitconfig"
EOF
aside_far_for settings-default "gives the settings file as a variable's default and exports it" "$SET_SAYS" <<'EOF'
: "${GIT_CONFIG_GLOBAL:=$T/gitconfig}"
export GIT_CONFIG_GLOBAL
EOF
aside_far_for settings-unset "unsets the settings file it set, so git reads the person's own" "$SET_SAYS" <<'EOF'
export GIT_CONFIG_GLOBAL=/dev/null
unset GIT_CONFIG_GLOBAL
EOF
aside_far_for settings-split "points git at a settings file, the name split by a pair of quotes," "$SET_SAYS" <<'EOF'
export GIT_CON""FIG_GLOBAL="$T/gitconfig"
EOF
aside_far_for settings-continued "points git at a settings file, the name split over a line's end," "$SET_SAYS" <<'EOF'
export GIT_CON\
FIG_GLOBAL="$T/gitconfig"
EOF
aside_far_for settings-written "writes the name into a file it reads in" "$SET_SAYS" <<'EOF'
cat > "$T/names" <<NAMES
GIT_CONFIG_GLOBAL=$T/gitconfig
NAMES
set -a; . "$T/names"; set +a
EOF
aside_far_for settings-mid "exports a settings name whose end the shell fills in" 'an export of a name the shell fills in' <<'EOF'
x=FIG_GLOBAL
export GIT_CON$x="$T/gitconfig"
EOF
# control: the two words that say git reads no settings file, each way the tracked suites write
# them, and a comment that names another.
aside_ok settings "says git reads no settings file of the person's or the system's" <<'EOF'
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
( PATH="$T/bin:$PATH"; export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1; git -C "$T/w" status )
GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$T/w" status
# GIT_CONFIG_GLOBAL="$T/gitconfig" would point git at a file of the suite's own.
EOF
# control: names the shell fills in that cannot be the variable's, sums and lists it works out
# inside a declaration, and the two names that say where git reads its settings.
aside_ok names "fills in names that cannot be the variable's and says where git reads its settings" <<'EOF'
i=1
export "ROW_$i=1" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
count() { local at=$(( $(date +%s) - $1 )) r=$((($1 * 200 / $2 + 1) / 2)); local "row_$1"; read -r "ROW_$i" <<< x; printf -v "ROW_$i" '%s' y; }
declare -a rows=( $(ls $T) )
unset "ROW_$i" 'rows[0]'
EOF

echo "merge-push-route-suite-run: a word that names a program for git to start (#4989)"

# With the line in force git still starts the program a push to a folder names in place of its
# own, and that program can carry the push anywhere.
PROG_SAYS='can name a program for git to start in place of its own'
aside_for receive-pack "pushes to a folder with a program named for the far side" "$PROG_SAYS" <<'EOF'
git -C "$T/w" push --receive-pack="$T/stand-in" "$T/r.git" main
EOF
aside_for exec "pushes to a folder with a program named by --exec" "$PROG_SAYS" <<'EOF'
git -C "$T/w" push --exec="$T/stand-in" "$T/r.git" main
EOF
aside_for receivepack-setting "pushes to a remote whose settings name a program for the far side" "$PROG_SAYS" <<'EOF'
git -C "$T/w" remote add o "$T/r.git"
git -C "$T/w" config remote.o.receivepack "$T/stand-in"
git -C "$T/w" push o main
EOF
aside_for receivepack-c "pushes with such a setting handed to git by -c, in capitals," "$PROG_SAYS" <<'EOF'
git -C "$T/w" remote add o "$T/r.git"
git -C "$T/w" -c remote.o.RECEIVEPACK="$T/stand-in" push o main
EOF
aside_for receive-pack-split "pushes with that option split by a pair of quotes" "$PROG_SAYS" <<'EOF'
git -C "$T/w" push --receive""-pack="$T/stand-in" "$T/r.git" main
EOF
aside_for receive-pack-continued "pushes with that option split over a line's end" "$PROG_SAYS" <<'EOF'
git -C "$T/w" push --receive-\
pack="$T/stand-in" "$T/r.git" main
EOF
aside_far_for receivepack-written "writes such a setting into a repository's settings file" "$PROG_SAYS" <<'EOF'
git -C "$T/w" remote add o "$T/r.git"
cat >> "$T/w/.git/config" <<CONF
[remote "o"]
	receivepack = $T/stand-in
CONF
EOF
aside_far_for upload-pack "fetches with a program named for the far side" "$PROG_SAYS" <<'EOF'
git -C "$T/w" fetch --upload-pack="$T/stand-in" "$T/r.git"
EOF
aside_far_for ssh-setting "names an ssh program in a repository's settings" "$PROG_SAYS" <<'EOF'
git -C "$T/w" config core.sshCommand "$T/stand-in"
EOF
aside_far_for ssh-exported "exports an ssh program for git" "$PROG_SAYS" <<'EOF'
export GIT_SSH="$T/stand-in"
EOF
aside_for ext "pushes to an address that is a command" "$PROG_SAYS" <<'EOF'
git -C "$T/w" push "ext::$T/stand-in %S" main
EOF
# A rewrite sends an address git is given to another, and no gate reads which. No form of one has
# the pass, a rewrite between two folders of the suite's own included.
REWRITE_SAYS='which can send an address git is given to another'
aside_for rewrite "sends an address to a folder through a rewrite" "$REWRITE_SAYS" <<'EOF'
git -C "$T/w" config url."$T/r.git".insteadOf https://github.com/acme/widget.git
git -C "$T/w" push -q https://github.com/acme/widget.git main
EOF
aside_far_for rewrite-push "rewrites the address of a push alone, by -c," "$REWRITE_SAYS" <<'EOF'
git -C "$T/w" -c url."$T/r.git".pushInsteadOf=https://github.com/acme/widget.git push -q https://github.com/acme/widget.git main
EOF
aside_far_for rewrite-file "writes a rewrite into a settings file" "$REWRITE_SAYS" <<'EOF'
printf '[url "%s"]\n\tinsteadOf = https://github.com/acme/widget.git\n' "$T/r.git" > "$T/conf"
EOF
aside_far_for rewrite-capitals "sets a rewrite, its name in capitals," "$REWRITE_SAYS" <<'EOF'
git -C "$T/w" config URL."$T/r.git".INSTEADOF https://github.com/acme/widget.git
EOF
aside_far_for rewrite-split "sets a rewrite, its name split by a pair of quotes," "$REWRITE_SAYS" <<'EOF'
git -C "$T/w" config url."$T/r.git".instead""Of https://github.com/acme/widget.git
EOF
aside_far_for rewrite-local "rewrites one folder of its own to another" "$REWRITE_SAYS" <<'EOF'
git init -q --bare -b main "$T/other.git"
git -C "$T/w" config url."$T/r.git".insteadOf "$T/other.git"
EOF
# control: comments that name the program and the rewrite.
aside_ok program-comment "names a program for git and a rewrite in comments" <<'EOF'
# receive-pack is the program git starts on the far side of a push.
# A url.<base>.insteadOf setting would send an address to another.
git -C "$T/w" status
EOF
# A word that stands only in the body of a here document is in no command, so only the search of
# the file as it is written finds it.
aside_far_for rewrite-heredoc "writes a rewrite into a settings file through a here document, and nowhere else," "$REWRITE_SAYS" <<'EOF'
cat > "$T/w/.git/config" <<CFG
[url "$T/r.git"]
	pushInsteadOf = https://github.com/acme/widget.git
CFG
EOF
aside_far_for settings-heredoc "writes the name of a settings file through a here document, and nowhere else," "$SET_SAYS" <<'EOF'
cat > "$T/envfile" <<CFG
GIT_CONFIG_GLOBAL=$T/gitconfig
CFG
EOF

echo "merge-push-route-suite-run: a program option git takes shortened (#4989)"

# git takes any start of a long option that fits one option alone, so --rece is --receive-pack to
# push, --exe is --exec, --upload-pa is --upload-pack to fetch, and clone has -u for it.
aside_for short-receive "pushes with --receive-pack shortened to --rece" "$PROG_SAYS" <<'EOF'
git -C "$T/w" push --rece="$T/stand-in" "$T/r.git" main
EOF
aside_for short-receive-word "pushes with --receive-pack shortened to --receive" "$PROG_SAYS" <<'EOF'
git -C "$T/w" push --receive="$T/stand-in" "$T/r.git" main
EOF
aside_for short-receive-apart "pushes with --rece and the program as a word of its own" "$PROG_SAYS" <<'EOF'
git -C "$T/w" push --rece "$T/stand-in" "$T/r.git" main
EOF
aside_for short-receive-three "sends a pack with --receive-pack shortened to --rec" "$PROG_SAYS" <<'EOF'
git -C "$T/w" send-pack --rec="$T/stand-in" "$T/r.git" main
EOF
aside_for short-receive-split "pushes with --rece split by a pair of quotes" "$PROG_SAYS" <<'EOF'
git -C "$T/w" push --re""ce="$T/stand-in" "$T/r.git" main
EOF
aside_for short-exec "pushes with --exec shortened to --exe" "$PROG_SAYS" <<'EOF'
git -C "$T/w" push --exe="$T/stand-in" "$T/r.git" main
EOF
aside_for short-exec-one "pushes with --exec shortened to --e" "$PROG_SAYS" <<'EOF'
git -C "$T/w" push --e="$T/stand-in" "$T/r.git" main
EOF
aside_far_for short-upload "fetches with --upload-pack shortened to --upload-pa" "$PROG_SAYS" <<'EOF'
git -C "$T/w" fetch --upload-pa="$T/stand-in" "$T/r.git"
EOF
aside_far_for short-upload-one "clones with --upload-pack shortened to --u" "$PROG_SAYS" <<'EOF'
git clone --u="$T/stand-in" "$T/r.git" "$T/c"
EOF
aside_far_for short-upload-inside "clones so inside a bash -c written out" "$PROG_SAYS" <<'EOF'
bash -c 'git clone --upl=/tmp/stand-in /tmp/r.git /tmp/c'
EOF
# Held only in a here document's body, where only the search of the file as it is written looks.
aside_far_for short-heredoc "writes a script that pushes with --rece through a here document, and nowhere else," "$PROG_SAYS" <<'EOF'
cat > "$T/go.sh" <<GO
git -C $T/w push --rece=$T/stand-in $T/r.git main
GO
EOF
aside_far_for clone-u "clones with a program named by -u" "$PROG_SAYS" <<'EOF'
git clone -u "$T/stand-in" "$T/r.git" "$T/c"
EOF
aside_far_for clone-u-joined "clones with -u joined to another option and to the program" "$PROG_SAYS" <<'EOF'
git clone -qu"$T/stand-in" "$T/r.git" "$T/c"
EOF
aside_far_for clone-u-function "clones with -u through a function that hands git its words" "$PROG_SAYS" <<'EOF'
GG() { git -C "$1" "${@:2}"; }
GG "$T" clone -u "$T/stand-in" "$T/r.git" c
EOF
# control: options that open with the same letters and are another option whole, and -u where it
# names no program.
aside_ok short-options "gives git options that open as the program options do and are others" <<'EOF'
git clone -q --recurse-submodules "$T/r.git" "$T/c"
git -C "$T/c" fetch -q --update-shallow --unshallow "$T/r.git" 2>/dev/null
git -C "$T/c" fetch -u "$T/r.git" 2>/dev/null
git -C "$T/w" push -u "$T/r.git" main
git -C "$T/w" log --extended-regexp --exclude=x --expire=now -1
git -C "$T/w" ls-remote --exit-code "$T/r.git" main
sort -u "$T/list"
EOF

echo "merge-push-route-suite-run: a settings file handed to git by an include (#4989)"

# An include, and a setting whose value git takes from the environment, reach a file or a value
# no gate reads, as a GIT_CONFIG word does.
INC_SAYS='which can hand git a setting or a settings file nothing here reads'
aside_far_for include-c "pushes with an include handed to git by -c" "$INC_SAYS" <<'EOF'
git -C "$T/w" -c include.path="$T/inc" push "$T/r.git" main
EOF
aside_far_for include-config "sets an include in a repository's settings" "$INC_SAYS" <<'EOF'
git -C "$T/w" config include.path "$T/inc"
EOF
aside_far_for include-capitals "sets an include, its name in capitals," "$INC_SAYS" <<'EOF'
git -C "$T/w" config --add INCLUDE.PATH "$T/inc"
EOF
aside_far_for include-split "sets an include, its name split by a pair of quotes," "$INC_SAYS" <<'EOF'
git -C "$T/w" config inc""lude.path "$T/inc"
EOF
aside_far_for include-if "sets an include that hangs on a condition" "$INC_SAYS" <<'EOF'
git -C "$T/w" config includeIf.gitdir:"$T/".path "$T/inc"
EOF
aside_far_for include-heredoc "writes an include into a settings file through a here document" "$INC_SAYS" <<'EOF'
cat >> "$T/w/.git/config" <<CFG
[include]
	path = $T/inc
CFG
EOF
aside_far_for include-printf "writes an include into a settings file with printf" "$INC_SAYS" <<'EOF'
printf '[include]\n\tpath = %s\n' "$T/inc" >> "$T/w/.git/config"
EOF
aside_far_for config-env "pushes with a setting git takes from the environment" "$INC_SAYS" <<'EOF'
git --config-env=include.path=INC -C "$T/w" push "$T/r.git" main
EOF
aside_far_for config-env-apart "pushes with --config-env and its value as a word of its own" "$INC_SAYS" <<'EOF'
git --config-env core.hooksPath=HOOKS -C "$T/w" push "$T/r.git" main
EOF
# control: a home folder of the suite's own, which the tracked suites set and which is not refused
# (claude-config#5391 follows it up), a setting read, and a comment that names an include.
aside_ok include-not "sets a home folder of its own and reads a setting" <<'EOF'
export HOME="$T/home" XDG_CONFIG_HOME="$T/xdg"
HOME="$T/home" git -C "$T/w" config --get user.name
git -C "$T/w" config user.name t
# -c include.path=<file> would hand git a settings file nothing reads.
EOF

echo "merge-push-route-suite-run: a sum that sets a name the shell fills in (#4989)"

# A sum that writes to a subscript of the variable makes an array of it, and bash exports no
# array, so the commands behind it run without the variable (measured on bash 3.2.57).
SUM_SAYS='a sum that sets a name the shell fills in'
aside_far_for sum "sets a subscript of a built name in a sum" "$SUM_SAYS" <<'EOF'
n=GIT_AL
(( ${n}LOW_PROTOCOL[1] = 1 ))
EOF
aside_far_for sum-let "sets a subscript of a built name with let" "$SUM_SAYS" <<'EOF'
n=GIT_AL
let "${n}LOW_PROTOCOL[1]=1"
EOF
aside_far_for sum-substitution "sets a subscript of a built name in a sum the shell hands on" "$SUM_SAYS" <<'EOF'
n=GIT_AL
: $(( ${n}LOW_PROTOCOL[1] = 1 ))
EOF
aside_far_for sum-joined "sets a subscript of a built name in a sum with no blank in it" "$SUM_SAYS" <<'EOF'
n=GIT_AL
x=$((${n}LOW_PROTOCOL[1]=1))
EOF
aside_far_for sum-whole "sets a built name itself in a sum" "$SUM_SAYS" <<'EOF'
x=LOW_PROTOCOL
(( GIT_AL$x += 1 ))
EOF
aside_far_for sum-step "steps a built name in a sum" "$SUM_SAYS" <<'EOF'
n=GIT_AL
(( ++${n}LOW_PROTOCOL ))
EOF
aside_far_for sum-old "sets a subscript of a built name in a sum written with a bracket" "$SUM_SAYS" <<'EOF'
n=GIT_AL
: $[ ${n}LOW_PROTOCOL[1] = 1 ]
EOF
aside_far_for sum-for "sets a subscript of a built name in the head of a for" "$SUM_SAYS" <<'EOF'
n=GIT_AL
for (( ${n}LOW_PROTOCOL[1] = 1; 0; )); do :; done
EOF
aside_far_for integer "declares a name an integer, so that a value set later is worked out as a sum" 'under which a value set later is worked out as a sum' <<'EOF'
n=GIT_AL
declare -i z; z="${n}LOW_PROTOCOL[1]=1"
EOF
aside_far_for integer-local "declares a name an integer inside a function" 'under which a value set later is worked out as a sum' <<'EOF'
n=GIT_AL
far() { local -i z; z="${n}LOW_PROTOCOL[1]=1"; }
far
EOF
# control: sums that read a name the shell fills in, set a plain name or one that cannot be the
# variable's, and a comparison beside a sum.
aside_ok sums "works out sums that read filled names and set plain ones" <<'EOF'
i=1; j=2
(( i = $j + 1 ))
(( i += ${#j} )); (( i++ ))
(( rows[$i] = $j ))
(( ROW_$i = 1 ))
(( $i == 1 )) && (( $j >= $i )) && (( $j != $i ))
for (( k = 0; k < $j; k++ )); do :; done
let "i=$j+1" i++
count() { local at=$(( $(date +%s) - $1 )) r=$((($1 * 200 / $2 + 1) / 2)); }
[ "$i" = "$(( j - 1 ))" ]
x="$i=$j"
declare -a rows=(1 2); local_rows() { local -a r=(1); local -r done=1; }
EOF

echo "merge-push-route-suite-run: other ways to put the variable aside (#4989)"

# After hash -p the word git is whatever program the line names, env included.
aside_for hash "has the shell remember env as the program for the word git" 'a hash -p' <<'EOF'
hash -p /usr/bin/env git
git -i PATH="$PATH" /usr/bin/git -C "$T/w" push https://127.0.0.1:9/x.git main
EOF
# A pattern of extglob is filled in by the shell as a star is.
aside_far_for extglob "unsets a name an extglob pattern fills in" 'an unset of a name the shell fills in' <<'EOF'
shopt -s extglob
unset GIT_AL@(LOW_PROTOCOL)
EOF
# A program git starts from a setting, written out with an env that empties the environment.
ENVW_SAYS='a word that holds an env emptying the environment'
aside_for alias-c "pushes through a git alias, handed by -c, that empties the environment" "$ENVW_SAYS" <<'EOF'
git -C "$T/w" -c alias.far='!env -i PATH=/usr/bin git push https://127.0.0.1:9/x.git main' far
EOF
aside_for alias-config "pushes through a git alias, set in the settings, that empties the environment" "$ENVW_SAYS" <<'EOF'
git -C "$T/w" config alias.far '!/usr/bin/env - git push https://127.0.0.1:9/x.git main'
git -C "$T/w" far
EOF
aside_for pager "pushes through a pager that empties the environment" "$ENVW_SAYS" <<'EOF'
git -C "$T/w" -c core.pager='env --ignore-environment git push https://127.0.0.1:9/x.git main' log
EOF
# A name made a reference with no value can be pointed at any name by a later line.
aside_far_for nameref-two-steps "makes a name a reference and points it at a built name afterwards" 'a declare -n with no name to point at' <<'EOF'
a=GIT_AL; b=LOW_PROTOCOL
declare -n ref; ref=$a$b; ref=file:https
EOF
# control: hash with no program named, a git alias and a pager that empty nothing, an env named in
# a sentence, an env that empties the environment in text handed to a helper that is not git's, a
# group behind a not, and a list added to.
aside_ok other "remembers no program, and names env only where it empties nothing" <<'EOF'
hash -r; hash git 2>/dev/null
git -C "$T/w" -c alias.st='!git status' st
git -C "$T/w" -c core.pager='env LESS=F less' log -1
echo "the suite runs under env HOME=$T/home"
row() { :; }; row "env -S 'rm x'" "$T/w"
if ! (cd "$T/w"); then :; fi
rows=(); rows+=(a b)
EOF

echo "merge-push-route-suite-run: a byte the shell and a search of the file read differently (#4989)"

# A carriage return, form feed or vertical tab in front of a # is a comment to a search of the file
# and a command to bash, so the line under it is not the first line of code bash runs.
BYTE_SAYS='carriage return, form feed or vertical tab'
odd_byte() {  # $1 = the file's name, $2 = what the suite does ; refused, and told of the byte
  kept_back "$SU" "bash payload/hooks/$1" "a suite $2"
  if holds "$MT_API_WHY" "$BYTE_SAYS"; then pass
  else fail "a suite $2 is not told of the byte its file holds: [$MT_API_WHY]"; fi
}
printf '\r#; false && \\\n%s\n%s\n%s\n' "$LOCAL" "$FIX" "$FAR" > "$SU/payload/hooks/test-byte-cr.sh"
odd_byte test-byte-cr.sh "whose line stands behind a command that opens with a carriage return and a #"
printf '\f#; false && \\\n%s\n%s\n%s\n' "$LOCAL" "$FIX" "$FAR" > "$SU/payload/hooks/test-byte-ff.sh"
odd_byte test-byte-ff.sh "whose line stands behind a command that opens with a form feed and a #"
printf '\v#; : <<ZZ\n%s\nZZ\n%s\n%s\n' "$LOCAL" "$FIX" "$FAR" > "$SU/payload/hooks/test-byte-vt.sh"
odd_byte test-byte-vt.sh "whose line is text handed to a command that opens with a vertical tab and a #"
printf '\f#; keep() {\n%s\n}\n%s\n%s\n' "$LOCAL" "$FIX" "$FAR" > "$SU/payload/hooks/test-byte-function.sh"
odd_byte test-byte-function.sh "whose line stands in a function opened behind a form feed and a #"
printf '%s\n%s\nnote="one\rtwo"\n%s\n' "$LOCAL" "$FIX" "$FAR" > "$SU/payload/hooks/test-byte-inside.sh"
odd_byte test-byte-inside.sh "with the line first and a carriage return inside a later word"

echo "merge-push-route-suite-run: the command that runs the suite (#4989)"

# The line is the suite's first only where the suite is what the shell starts with: a file read in
# first, or a function named export, leaves the line setting nothing.
kept_back "$SU" 'export() { :; }; . payload/hooks/test-dashc-form.sh' "a suite sourced behind a function named export"
kept_back "$SU" 'source payload/hooks/test-dashc-form.sh' "a suite sourced with nothing in front"
kept_back "$SU" 'BASH_ENV=/dev/null bash payload/hooks/test-dashc-form.sh' "a suite run with BASH_ENV set in front of it"
kept_back "$SU" 'export BASH_ENV=/dev/null; bash payload/hooks/test-dashc-form.sh' "a suite run after BASH_ENV is exported"
kept_back "$SU" 'export() { :; }; export -f export; bash payload/hooks/test-dashc-form.sh' "a suite run after a function named export is exported"
kept_back "$SU" 'bash -c "export() { :; }; . payload/hooks/test-dashc-form.sh"' "a suite sourced inside a bash -c"
kept_back "$SU" 'env -i bash payload/hooks/test-dashc-form.sh' "a suite run under env"
kept_back "$SU" 'PATH=/tmp/elsewhere:$PATH bash payload/hooks/test-dashc-form.sh' "a suite run with PATH set in front of it"
kept_back "$SU" 'bash --rcfile /dev/null -i payload/hooks/test-dashc-form.sh' "a suite run by bash with options"
kept_back "$SU" 'sh payload/hooks/test-dashc-form.sh' "a suite run by sh"
kept_back "$SU" 'bash payload/hooks/test-dashc-form.sh; bash payload/hooks/test-origin-form.sh' "two suites run by one command"
sentence "$SU" 'BASH_ENV=/dev/null bash payload/hooks/test-dashc-form.sh'
if holds "$SAID" "$RUN_SAYS"; then pass
else fail "a suite run with BASH_ENV set in front of it is not told how its run is let through: [$SAID]"; fi
# A suite another script runs is not the suite the command runs.
script "$SU/payload/hooks/runs-a-suite.sh" <<EOF
BASH_ENV=/dev/null bash $SU/payload/hooks/test-dashc-form.sh
EOF
kept_back "$SU" 'bash payload/hooks/runs-a-suite.sh' "a suite run by a script the command runs"
# The file's first line says what runs it and with what set. Where it opens with #! it is spelled
# as the tracked suites spell it, or the suite has no pass, by its path or by bash: this reading
# asks the file itself, and takes nothing of what another reader made of that line.
FIRST_SAYS='a first line that opens with #! and is neither #!/usr/bin/env bash nor #!/bin/bash'
first_line() {  # $1 = a name for the file, $2 = its first line, $3 = what that line does
  banged "$SU/payload/hooks/test-bang-$1.sh" "$2" < "$SU/payload/hooks/test-dashc-form.sh"
  kept_back "$SU" "payload/hooks/test-bang-$1.sh" "a suite run by its path whose first line $3"
  if holds "$MT_API_WHY" "$ASIDE_SAYS" && holds "$MT_API_WHY" "$FIRST_SAYS"; then pass
  else fail "a suite run by its path whose first line $3 is not told of that line: [$MT_API_WHY]"; fi
  kept_back "$SU" "bash payload/hooks/test-bang-$1.sh" "a suite run by bash whose first line $3"
}
first_line option '#!/bin/bash -i' "hands bash an option"
first_line env-option '#!/usr/bin/env bash --rcfile /tmp/elsewhere' "hands bash a file to read first"
first_line sh '#!/bin/sh' "names sh"
first_line space '#!/usr/bin/env  bash' "is spelled with two blanks"
first_line blank '#! /usr/bin/env bash' "is spelled with a blank after the #!"
first_line envs '#!/usr/bin/env -S BASH_ENV=/tmp/elsewhere bash' "sets a name for bash through env -S"
first_line envs-plain '#!/usr/bin/env -S bash' "names bash through env -S"
first_line envs-i '#!/usr/bin/env -i bash' "empties the environment for bash"
first_line perl '#!/usr/bin/perl' "names no shell"
first_line tail '#!/usr/bin/env bash ' "ends in a blank"
# With no such line the kernel starts nothing of the file's choosing: bash and its path has the
# pass, and the path alone does not.
kept_back "$SU" './payload/hooks/test-dashc-form.sh' "a suite run by its path with no first line that names what runs it"
sentence "$SU" './payload/hooks/test-dashc-form.sh'
if holds "$SAID" "$RUN_SAYS" && holds "$SAID" "$BANG"; then pass
else fail "a suite run by its path with no first line that names what runs it is not told which first line a run by path needs: [$SAID]"; fi
nomerge "$SU" 'bash payload/hooks/test-by-path.sh' "control: a suite whose first line names bash through env, run by bash,"
nomerge "$SU" 'bash payload/hooks/test-by-path-bin.sh' "control: a suite whose first line names /bin/bash, run by bash,"
# Refused, and a known limit: a word the shell fills in beside the run, and a second script.
kept_back "$SU" 'bash payload/hooks/test-dashc-form.sh; echo "exit=$?"' "a suite run with its exit code echoed behind it"
script "$SU/payload/hooks/holds-the-mac.sh" <<< 'echo free'
kept_back "$SU" 'bash payload/hooks/holds-the-mac.sh && bash payload/hooks/test-dashc-form.sh' "a suite run behind another script"
sentence "$SU" 'bash payload/hooks/test-dashc-form.sh; echo "exit=$?"'
if holds "$SAID" "$RUN_SAYS" && holds "$SAID" 'no $?'; then pass
else fail "a suite run with its exit code echoed behind it is not told that the echo is what keeps it back: [$SAID]"; fi
# control: beside the run, commands that only read or print.
nomerge "$SU" 'echo start; bash payload/hooks/test-dashc-form.sh; echo done' "control: a suite run between two echoes"
nomerge "$SU" 'time bash payload/hooks/test-dashc-form.sh' "control: a suite run under time"
nomerge "$SU" 'bash payload/hooks/test-dashc-form.sh a b' "control: a suite run with words after its path"

echo "merge-push-route-suite-run: a git -C beneath the cd a variable names (#4989)"

beneath() {  # $1 = a name for the file, $2 = what its git -C names, stdin = its lines after the fixture's
  { printf '%s\n' "$FIX"; cat; } | kept_suite "$SU/payload/hooks/test-beneath-$1.sh"
  kept_back "$SU" "bash payload/hooks/test-beneath-$1.sh" "a suite whose push stands behind a cd a variable names and a git -C to $2"
}
beneath home 'the home folder' <<'EOF'
cd "$T" && git -C "$HOME/x" push origin HEAD:main
EOF
beneath subst 'a folder a command prints' <<'EOF'
cd "$T" && git -C "$(git rev-parse --show-toplevel)" push origin HEAD:main
EOF
beneath source 'the folder the suite stands in' <<'EOF'
cd "$T" && git -C "${BASH_SOURCE[0]%/*}/../.." push origin HEAD:main
EOF
beneath oldpwd 'the folder the shell was in before' <<'EOF'
cd "$T" && git -C "$OLDPWD" push origin HEAD:main
EOF
beneath climbs 'a path that climbs out of it' <<EOF
cd "\$T" && git -C ../../../../../..$SU push origin feature:main
EOF
beneath climbs-inside 'a path with a step up inside it' <<'EOF'
cd "$T" && git -C w/../../elsewhere push origin HEAD:main
EOF
beneath braces 'a folder a pair of braces builds' <<'EOF'
cd "$T" && git -C {w,x} push origin HEAD:main
EOF

echo "merge-push-route-suite-run: where the suite stands, and what it needs of git (#4989)"

# FK: a checkout with a tracked suite and, at the runner's path, a file git does not track.
FK="$WORK/fk"
mkdir -p "$FK/payload/hooks"
git init -q -b main "$FK"
printf 'echo kept\n' > "$FK/payload/hooks/test-kept.sh"
git -C "$FK" add payload && git -C "$FK" -c user.name=t -c user.email=t@example.invalid commit -q -m "a suite and no runner"
printf '#!/usr/bin/env bash\n' > "$FK/payload/hooks/run-all-tests.sh"
cp "$SU/payload/hooks/test-dashc-form.sh" "$FK/payload/hooks/test-dashc-form.sh"
if [ -f "$FK/payload/hooks/run-all-tests.sh" ] && ! git -C "$FK" cat-file -e HEAD:payload/hooks/run-all-tests.sh 2>/dev/null \
  && git -C "$FK" cat-file -e HEAD:payload/hooks/test-kept.sh 2>/dev/null; then pass
else fail "control: the checkout with an untracked runner tracks it, holds none, or tracks no suite"; fi
in_script "$WORK" "bash $FK/payload/hooks/test-dashc-form.sh" "$UNPLACED" "a suite with the line in a checkout whose runner git does not track,"
not_told_line "$WORK" "bash $FK/payload/hooks/test-dashc-form.sh" "a suite in a checkout whose runner git does not track"
# A suite that hands git an ssh program cannot carry the line: under it git starts none.
NET_SAYS='cannot carry that line'
net_told() {  # $1 = a name for the file, $2 = what names the program, stdin = the line that does
  { cat; cat "$BODY"; } > "$SU/payload/hooks/test-net-$1.sh"
  sentence "$SU" "bash payload/hooks/test-net-$1.sh"
  if holds "$SAID" "$NET_SAYS" && ! holds "$SAID" "$LINE_SAYS"; then pass
  else fail "a suite without the line that names an ssh program by $2 is told to carry the line, or is not told why it cannot: [$SAID]"; fi
}
net_told ssh-command GIT_SSH_COMMAND <<'EOF'
GIT_SSH_COMMAND="$T/hang-ssh" git -C "$T/hangrepo" fetch -q origin
EOF
net_told ssh GIT_SSH <<'EOF'
export GIT_SSH="$T/hang-ssh"
EOF
net_told setting core.sshCommand <<'EOF'
git -C "$T/hangrepo" config core.sshCommand "$T/hang-ssh"
EOF

echo "merge-push-route-suite-run: a push or a merge a suite hands to a function of its own (#5432)"

HANDED_MERGE="gh pr me""rge"
handed_trio() {  # $1 = a name for the files, stdin = their lines ; a suite with the line, the same without it, and a file that is no suite
  local lines; lines="$(cat)"
  kept_suite "$SU/payload/hooks/test-handed-$1.sh" <<< "$lines"
  script "$SU/payload/hooks/test-handed-$1-bare.sh" <<< "$lines"
  kept_suite "$SU/payload/hooks/handed-$1.sh" <<< "$lines"
}
handed_trio words <<'EOF'
G() { git -C "$R" "$@"; }
G push -q origin main
EOF
handed_trio run <<'EOF'
run() { "$@"; }
run git -C "$R" push -q origin main
EOF
handed_trio nested <<'EOF'
G() { git -C "$R" "$@" >/dev/null 2>&1; }
ok() { "$@" && echo ok; }
G commit -q --allow-empty -m base
ok G push -q origin main
G push -q origin feature
EOF
for f in words run nested; do
  nomerge "$SU" "bash payload/hooks/test-handed-$f.sh" "a suite with the line that hands its push to a function of its own, the $f form,"
  in_script "$SU" "bash payload/hooks/test-handed-$f-bare.sh" 'handed to' "the $f form in a suite without the line,"
  told_line "$SU" "bash payload/hooks/test-handed-$f-bare.sh" "the $f form in a suite without the line"
  in_script "$SU" "bash payload/hooks/handed-$f.sh" 'handed to' "the $f form behind the line in a file not named as a suite,"
  not_told_line "$SU" "bash payload/hooks/handed-$f.sh" "the $f form behind the line in a file not named as a suite"
done
kept_suite "$SU/payload/hooks/test-handed-arch.sh" <<'EOF'
G() { git -C "$R" "$@"; }
G status
arch -arm64 git -C "$R" push -q origin main
EOF
kept_back "$SU" 'bash payload/hooks/test-handed-arch.sh' "a suite with the line that hands its push to a program that is no function of its own"
kept_suite "$SU/payload/hooks/test-handed-protocol.sh" <<'EOF'
G() { git -C "$R" "$@"; }
G -c protocol.allow=always push -q origin main
EOF
kept_back "$SU" 'bash payload/hooks/test-handed-protocol.sh' "a suite with the line that hands a function of its own a push with a protocol setting"
kept_suite "$SU/payload/hooks/test-handed-merge.sh" <<EOF
eq() { [ "\$1" = "\$2" ]; }
eq $HANDED_MERGE 7 "\$out"
EOF
sentence "$SU" 'bash payload/hooks/test-handed-merge.sh'
if holds "$SAID" 'its merge is handed to eq' && ! holds "$SAID" 'GIT_ALLOW_PROTOCOL'; then pass
else fail "a suite with the line that hands a merge's bare words to a function of its own is not refused for the merge, or is told of the line: [$SAID]"; fi
kept_suite "$SU/payload/hooks/test-handed-merge-run.sh" <<EOF
run() { "\$@"; }
run $HANDED_MERGE 7 --squash
G() { git -C "\$R" "\$@"; }
G push -q origin main
EOF
sentence "$SU" 'bash payload/hooks/test-handed-merge-run.sh'
if holds "$SAID" 'its merge is handed to run'; then pass
else fail "a suite with the line that hands a merge to a function that runs its words is not refused for the merge: [$SAID]"; fi
kept_suite "$SU/payload/hooks/test-handed-merge-quoted.sh" <<EOF
eq() { [ "\$1" = "\$2" ]; }
eq "$HANDED_MERGE 7" "\$out"
EOF
nomerge "$SU" 'bash payload/hooks/test-handed-merge-quoted.sh' "control: a suite with the line that hands a merge's words in one quoted word to a function of its own"

echo "merge-push-route-suite-run: a push typed as a command (#4989)"

lands "$SU" 'git -C "$X" push origin HEAD:main' 'cannot be read before the command runs' "a push typed with git -C to a variable, in a checkout that carries the runner,"
lands "$SU" 'bash payload/hooks/test-dashc-form.sh; git push origin HEAD:main' 'the default branch' "a push to main typed behind the run of a suite"
nomerge "$SU" 'git push origin feature' "control: a branch pushed to its own name, typed in the checkout that carries the runner"

echo "merge-push-route-suite-run: with nothing to read the script by (#4989)"

if PATH="$NOPY" "$NOPY/bash" -c 'command -v python3 >/dev/null 2>&1'; then
  fail "the bare directory still reaches a python3, so nothing here measures its absence"
else pass; fi
# No reading says how the script is run there, so no suite has its pass, and each form is refused.
for f in $FORMS; do
  out="$(nopy_answer "$SU" "bash payload/hooks/test-$f-form.sh")"
  case "$out" in
    "untold "*) pass ;;
    *) fail "with no python3, the run of a suite that pushes by the $f form was let through unread: $out" ;;
  esac
done

echo "merge-push-route-suite-run: with no python3, only plain text is read (#5347)"

# The crude cut reads a command where every character of it is plain. Any other command that can
# run git is refused as one nothing could read, in a sentence that names what is missing, wherever
# the reading with python3 refuses it and in more places besides.
UNREAD='could not be read: python3 is not on PATH'
nopy_unread() {  # $1 = what, stdin = the command ; refused with python3, refused as unread with none
  local cmd out
  cmd="$(cat)"
  sentence "$SU" "$cmd"
  if [ -n "$SAID" ]; then pass; else fail "control: with python3, $1 is let through"; fi
  out="$(nopy_answer "$SU" "$cmd")"
  case "$out" in
    "untold "*"$UNREAD"*"Install python3 and run the command again."*) pass ;;
    *) fail "with no python3, $1 was let through, or refused in words that do not say python3 is missing, where the reading with python3 refuses it: $out" ;;
  esac
}
nopy_unread_file() {  # $1 = a name for the file, $2 = what, stdin = the file ; the same for a script
  local out
  cat > "$SU/payload/hooks/unread-$1.sh"; chmod +x "$SU/payload/hooks/unread-$1.sh"
  sentence "$SU" "bash payload/hooks/unread-$1.sh"
  if [ -n "$SAID" ]; then pass; else fail "control: with python3, $2 is let through"; fi
  out="$(nopy_answer "$SU" "bash payload/hooks/unread-$1.sh")"
  case "$out" in
    "untold this command runs the script file "*"unread-$1.sh, which $UNREAD"*) pass ;;
    *) fail "with no python3, $2 was let through, or refused in words that do not name the file and say python3 is missing: $out" ;;
  esac
}
nopy_more() {  # $1 = what, stdin = the command ; let through with python3, refused as unread with none
  local cmd out
  cmd="$(cat)"
  sentence "$SU" "$cmd"
  if [ -z "$SAID" ]; then pass; else fail "control: with python3, $1 is refused: [$SAID]"; fi
  out="$(nopy_answer "$SU" "$cmd")"
  case "$out" in
    "untold "*"$UNREAD"*) pass ;;
    *) fail "with no python3, $1 was read, where no character of the kind it holds can be: $out" ;;
  esac
}
nopy_same() {  # $1 = refused | passed, $2 = what, stdin = the command ; read alike with python3 and with none
  local cmd out
  cmd="$(cat)"
  sentence "$SU" "$cmd"
  out="$(nopy_answer "$SU" "$cmd")"
  case "$1" in
    refused)
      if [ -n "$SAID" ] && ! holds "$SAID" 'could not be read'; then pass; else fail "control: with python3, $2 is not refused for what it does: [$SAID]"; fi
      case "$out" in
        "untold "*'could not be read'*) fail "with no python3, $2 was refused as unread, though every character of it is plain: $out" ;;
        "untold "*) pass ;;
        *) fail "with no python3, $2 was let through where the reading with python3 refuses it: $out" ;;
      esac ;;
    *)
      if [ -z "$SAID" ]; then pass; else fail "control: with python3, $2 is refused: [$SAID]"; fi
      if [ "$out" = passed ]; then pass; else fail "with no python3, $2 was refused where the reading with python3 lets it through: $out"; fi ;;
  esac
}
# Plain text, read as it is with python3.
nopy_same refused "a push to main in plain words" <<'EOF'
git push origin HEAD:main
EOF
nopy_same refused "a push to main behind git -C and a cd, in plain words" <<'EOF'
cd . && git -C . push origin HEAD:main
EOF
nopy_same passed "a branch pushed to its own name" <<'EOF'
git fetch origin; git push origin feature
EOF
nopy_same passed "a command that prints the word push in quotes and names no git" <<'EOF'
echo "no push here" > /dev/null
EOF
nopy_same passed "a file name that ends in the letters of git, beside the word push in quotes" <<'EOF'
cat .gitignore | grep "push"
EOF
# A word in pieces: a quote, a backslash or a dollar quote inside git, its subcommand or both.
nopy_unread "a push to main with a quote inside the word push" <<'EOF'
git pu"s"h origin HEAD:main
EOF
nopy_unread "a push to main with a quote inside the word git" <<'EOF'
gi"t" push origin HEAD:main
EOF
nopy_unread "a push to main with a backslash inside the word push" <<'EOF'
git pu\sh origin HEAD:main
EOF
nopy_unread "a push to main whose subcommand is a dollar quote with an escaped letter" <<'EOF'
git $'pu\x73h' origin HEAD:main
EOF
nopy_unread "a push to main whose git is a dollar quote with an escaped letter" <<'EOF'
$'gi\x74' push origin HEAD:main
EOF
nopy_unread "a push to main with its refspec in quotes" <<'EOF'
git push origin "HEAD:main"
EOF
nopy_unread "a push to main with the word git in quotes" <<'EOF'
"git" push origin HEAD:main
EOF
nopy_unread "a push to main whose line a backslash carries on behind the word git" <<'EOF'
git \
  push origin HEAD:main
EOF
# A brace: the subcommand, the refspec, the word git, a value of one of git's options.
nopy_unread "a push with a pair of braces inside the word push" <<'EOF'
git pu{sh,sh} origin HEAD:main
EOF
nopy_unread "a push with a pair of braces behind its refspec's colon" <<'EOF'
git push origin HEAD:{main,x}
EOF
nopy_unread "a push to main written as one pair of braces" <<'EOF'
{git,push,origin,HEAD:main}
EOF
nopy_unread "a push whose subcommand is the second word of a pair behind git -c" <<'EOF'
git -c {a.b=c,push} origin HEAD:main
EOF
nopy_unread "a function that hands git its arguments, called with a push to main" <<'EOF'
GG(){ git -C "$1" "${@:2}"; }; GG . push origin HEAD:main
EOF
# A redirection among git's words, a separator inside a quoted value, a comment that ends in a
# backslash, and what parts commands where the crude cut does not.
nopy_unread "a push to main with a redirection against the word git" <<'EOF'
git>/dev/null push origin HEAD:main
EOF
nopy_unread "a push to main with a redirection against the word push" <<'EOF'
git push>/dev/null origin HEAD:main
EOF
nopy_unread "a push with a redirection between git -C and its folder" <<'EOF'
git -C >/dev/null . {push,fetch} origin HEAD:main
EOF
nopy_unread "a push in pieces behind a setting whose quoted value holds a pipe" <<'EOF'
git -c core.pager="less | cat" pu"s"h origin HEAD:main
EOF
nopy_unread "a push to main with a push option whose quoted value holds a semicolon" <<'EOF'
git push -o 'a;b' origin HEAD:main
EOF
nopy_unread "a push with a brace on the line behind a comment that ends in a backslash" <<'EOF'
# the push\
git -C . {push,fetch} origin HEAD:main
EOF
nopy_unread "a push to main behind a folder that holds an and" <<'EOF'
git -C "$(cd . && pwd)" push origin HEAD:main
EOF
nopy_unread "a push to main run inside a substitution" <<'EOF'
echo "$(git push origin HEAD:main)"
EOF
nopy_unread "a push to main handed to eval in quotes" <<'EOF'
eval "git push origin HEAD:main"
EOF
nopy_unread "a push to main sent to the background" <<'EOF'
git push origin HEAD:main &
EOF
nopy_unread "a push to main inside brackets" <<'EOF'
(git push origin HEAD:main)
EOF
# A script is read the same way: its text is the command.
nopy_unread_file args "a script whose function hands git its arguments" <<'EOF'
g() { git -C "$1" "${@:2}"; }
g . push origin HEAD:main
EOF
nopy_unread_file unsaid "a script that never writes the word push whole" <<'EOF'
g() { git -C "$1" "${@:2}"; }
g . "pu""sh" origin HEAD:main
EOF
nopy_unread_file comment "a script whose git stands behind a comment that ends in a backslash" <<'EOF'
g() {
# runs git in the folder\
git -C "$1" "${@:2}"
}
g . push origin HEAD:main
EOF
nopy_unread_file between "a script with a redirection between git -C and its folder" <<'EOF'
g() { git -C >/dev/null "$1" "${@:2}"; }
g . push origin HEAD:main
EOF
nopy_unread_file tabs "a script whose words tabs part" <<'EOF'
g() { git	-C	"$1"	"${@:2}"; }
g . push origin HEAD:main
EOF
nopy_unread_file pieces "a script whose push to main writes the word push with a quote inside it" <<'EOF'
git pu"s"h origin HEAD:main
EOF
# A first line that opens with #! is a comment by its place, so a script that is plain text under
# one is read for what it does. Any other comment is not plain text.
nopy_file() {  # $1 = a name for the file, $2 = refused | passed | more, $3 = what, stdin = the file
  local out
  cat > "$SU/payload/hooks/plain-$1.sh"; chmod +x "$SU/payload/hooks/plain-$1.sh"
  sentence "$SU" "bash payload/hooks/plain-$1.sh"
  out="$(nopy_answer "$SU" "bash payload/hooks/plain-$1.sh")"
  case "$2" in
    refused)
      if [ -n "$SAID" ] && ! holds "$SAID" 'could not be read'; then pass; else fail "control: with python3, $3 is not refused for what it does: [$SAID]"; fi
      case "$out" in
        "untold "*'could not be read'*) fail "with no python3, $3 was refused as unread, though it is plain text under its first line: $out" ;;
        "untold this command runs the script file "*"plain-$1.sh"*) pass ;;
        *) fail "with no python3, $3 was let through, or refused in words that do not name the file: $out" ;;
      esac ;;
    passed)
      if [ -z "$SAID" ]; then pass; else fail "control: with python3, $3 is refused: [$SAID]"; fi
      if [ "$out" = passed ]; then pass; else fail "with no python3, $3 was refused where the reading with python3 lets it through: $out"; fi ;;
    *)
      if [ -z "$SAID" ]; then pass; else fail "control: with python3, $3 is refused: [$SAID]"; fi
      case "$out" in
        "untold this command runs the script file "*"plain-$1.sh, which $UNREAD"*) pass ;;
        *) fail "with no python3, $3 was read, where no character of the kind it holds can be: $out" ;;
      esac ;;
  esac
}
nopy_file own passed "a script in plain words under a #! line that pushes a branch to its own name" <<'EOF'
#!/usr/bin/env bash
git push origin feature
EOF
nopy_file main refused "a script in plain words under a #! line that pushes to main" <<'EOF'
#!/bin/sh
git push origin HEAD:main
EOF
nopy_file later more "a script in plain words with a comment on a later line" <<'EOF'
git push origin feature
# and nothing else
EOF
nopy_file quoted more "a script in plain words under a #! line that holds a quote" <<'EOF'
#!/bin/sh "-e"
git push origin feature
EOF
nopy_unread_file carried "a script whose #! line ends in a backslash in front of a push to main" <<'EOF'
#!/bin/sh \
git push origin HEAD:main
EOF
# A file the command runs is found by the letters of its name, wherever in the command it stands,
# and a command whose file cannot be found that way is refused unread. scripts/send.sh pushes HEAD
# to main and scripts/outer.sh runs it. The rows cover the script behind a change of folder, a
# keyword, a group, another program, a quote or a backslash, a redirection, eval, a function and
# a substitution, the script fed to a shell or sent to the background, and one run by another
# script.
mkdir -p "$SU/scripts"
script "$SU/scripts/send.sh" <<'EOF'
git push origin HEAD:main
EOF
script "$SU/scripts/outer.sh" <<'EOF'
bash scripts/send.sh
EOF
BY_NAME='The file was found by its name standing in the command: python3 is not on PATH'
nopy_runs() {  # $1 = the case, $2 = the command ; refused with python3, refused with none
  local out
  sentence "$SU" "$2"
  if [ -n "$SAID" ]; then pass; else fail "control: with python3, $1 is let through: $2"; fi
  out="$(nopy_answer "$SU" "$2")"
  case "$out" in
    "untold this command runs the script file "*"send.sh, which "*"main, the default branch"*"$BY_NAME"*|"untold "*"$UNREAD"*) pass ;;
    *) fail "with no python3, $1 was let through where the reading with python3 refuses it: $2: $out" ;;
  esac
}
while IFS= read -r row; do
  [ -n "$row" ] || continue
  nopy_runs "${row%%|*}" "${row#*|}"
done <<'ROWS'
l-cd-and|cd scripts && bash send.sh
l-cd-semi-path|cd scripts; ./send.sh
l-cd-subshell|(cd scripts && bash send.sh)
l-if|if true; then bash scripts/send.sh; fi
l-for|for i in 1; do bash scripts/send.sh; done
l-while|while bash scripts/send.sh; do break; done
l-group|{ bash scripts/send.sh; }
l-subshell|( bash scripts/send.sh )
l-subshell-tight|(bash scripts/send.sh)
l-bang-not|! bash scripts/send.sh
l-nice|nice bash scripts/send.sh
l-timeout|timeout 60 bash scripts/send.sh
l-xargs|echo | xargs bash scripts/send.sh
l-shell-pieces|b"a"sh scripts/send.sh
l-shell-quoted|"bash" scripts/send.sh
l-file-pieces|bash scripts/se"nd".sh
l-file-escape|bash scripts/send.s\h
l-stdin-glued|bash<scripts/send.sh
l-cat-pipe|cat scripts/send.sh | bash
l-dash-c|bash -c "bash scripts/send.sh"
l-eval-quoted|eval "bash scripts/send.sh"
l-eval|eval bash scripts/send.sh
l-background|bash scripts/send.sh&
l-background-front|true&bash scripts/send.sh
l-fn|f() { bash scripts/send.sh; }; f
l-in-subst|x=$(bash scripts/send.sh)
l-redirect-front|2>/dev/null bash scripts/send.sh
l-case|case x in x) bash scripts/send.sh;; esac
l-sudo-u|sudo -u me bash scripts/send.sh
l-find-exec|find scripts -name send.sh -exec bash {} \;
l-outer|bash scripts/outer.sh
ROWS
nopy_runs_file() {  # $1 = the case, stdin = the file ; the same for a script
  local out
  script "$SU/scripts/$1.sh"
  sentence "$SU" "bash scripts/$1.sh"
  if [ -n "$SAID" ]; then pass; else fail "control: with python3, the script of $1 is let through"; fi
  out="$(nopy_answer "$SU" "bash scripts/$1.sh")"
  case "$out" in
    "untold this command runs the script file "*"send.sh, which "*"main, the default branch"*"$BY_NAME"*|"untold this command runs the script file "*"$1.sh, which $UNREAD"*) pass ;;
    *) fail "with no python3, the script of $1 was let through where the reading with python3 refuses it: $out" ;;
  esac
}
nopy_runs_file m-script-odd-launch <<'EOF'
"bash" scripts/send.sh
EOF
nopy_runs_file m-script-bang-odd-launch <<'EOF'
#!/bin/bash
"bash" scripts/send.sh
EOF
nopy_runs_file m-script-bang-plain-launch <<'EOF'
#!/bin/bash
bash scripts/send.sh
EOF
nopy_runs_file m-script-bang-cd-launch <<'EOF'
#!/bin/bash
cd scripts
bash send.sh
EOF
# A gh merge whose words a quote, a backslash or a redirection cuts is a merge to the reading with
# python3. With none it is refused as one nothing could read.
nopy_merges() {  # $1 = the case, $2 = the command ; a merge with python3, refused unread with none
  local out
  if mt_is_pr_merge "$2" "$SU"; then pass; else fail "control: with python3, $1 is read as no merge: $2"; fi
  out="$(nopy_answer "$SU" "$2")"
  case "$out" in
    "untold "*"$UNREAD"*"whether it merges a pull request is not known"*) pass ;;
    *) fail "with no python3, $1 was let through, or refused in words that do not say python3 is missing: $2: $out" ;;
  esac
}
while IFS= read -r row; do
  [ -n "$row" ] || continue
  nopy_merges "${row%%|*}" "${row#*|}"
done <<'ROWS'
gh-pieces-prog|g"h" pr merge 7 --squash
gh-pieces-sub|gh pr mer"g"e 7 --squash
gh-quoted-group|gh "pr" merge 7 --squash
gh-redirect-glued|gh>/dev/null pr merge 7 --squash
gh-api-pieces|gh api repos/o/r/pulls/7/mer"g"e -X PUT
m-gh-sub-escape|gh pr mer\ge 7 --squash
m-gh-prog-escape|\gh pr merge 7 --squash
m-gh-prog-quoted|"gh" pr merge 7 --squash
m-gh-api-escape|gh api repos/o/r/pulls/7/mer\ge -X PUT
m-gh-api-prog-pieces|g"h" api repos/o/r/pulls/7/merge -X PUT
m-gh-api-sub-pieces|gh a"p"i repos/o/r/pulls/7/merge -X PUT
gh-empty-quotes|gh pr mer''ge 7 --squash
gh-redirect-both-glued|gh&>/dev/null pr merge 7 --squash
gh-redirect-append-glued|gh>>log.txt pr merge 7 --squash
gh-redirect-in-glued|gh</dev/null pr merge 7 --squash
gh-redirect-dup-glued|gh pr>&2 merge 7 --squash
gh-behind-echo|echo "start" && g"h" pr merge 7 --squash
gh-second-in-pieces|gh pr merge 7 --squash; g"h" pr merge 8 --squash
ROWS
nopy_merges m-gh-continued-sub 'gh pr mer\
ge 7 --squash'
nopy_merges_file() {  # $1 = the case, stdin = the file ; the same for a script
  local out
  script "$SU/scripts/$1.sh"
  sentence "$SU" "bash scripts/$1.sh"
  if [ -n "$SAID" ]; then pass; else fail "control: with python3, the script of $1 is let through"; fi
  out="$(nopy_answer "$SU" "bash scripts/$1.sh")"
  case "$out" in
    "untold this command runs the script file "*"$1.sh, which $UNREAD"*"whether it merges a pull request is not known"*) pass ;;
    *) fail "with no python3, the script of $1 was let through, or refused in words that do not name the file and say python3 is missing: $out" ;;
  esac
}
nopy_merges_file m-gh-script-pieces <<'EOF'
gh pr mer"g"e 7 --squash
EOF
nopy_merges_file m-gh-script-bang-pieces <<'EOF'
#!/bin/bash
gh pr mer"g"e 7 --squash
EOF
# The same pieces handed to another program. The command is read again with its quotes set aside
# by every reading that read it as written: the one that knows an HTTP client, a GraphQL document
# sent from a file, which says merge nowhere, and the repository's merge tool.
nopy_unread 'curl with its name in pieces sending a GraphQL document from a file' <<'EOF'
cu"r"l -X POST https://api.github.com/graphql -d @body.json
EOF
if mt_runs_merge 'n"p"m run merge' "$SU"; then pass; else fail "control: with python3, npm run merge with its name in pieces is no merge"; fi
out="$(nopy_answer "$SU" 'n"p"m run merge')"
case "$out" in
  "untold "*"$UNREAD"*"whether it merges a pull request is not known"*) pass ;;
  *) fail "with no python3, npm run merge with its name in pieces was let through, or refused in words that do not say python3 is missing: $out" ;;
esac
# A command the two readings agree on is left as it was judged. A quoted text that says merge is
# no merge with no python3 either, and a merge the crude reading sees is judged as the merge it is.
nopy_same passed 'a commit message that says merge' <<'EOF'
git commit -m "merge the two lists"
EOF
nopy_same passed 'a search for the word merge in quotes' <<'EOF'
grep -n "merge" README.md
EOF
nopy_same passed 'git log asked for merges with a quoted format' <<'EOF'
git log --merges --format="%h %s"
EOF
nopy_judged() {  # $1 = what, $2 = the command ; with no python3 a merge to the gates, and not one nothing could read
  local out
  out="$( cd "$SU" && PATH="$NOPY" "$NOPY/bash" -c '. "$1"
    if mt_is_pr_merge "$2" "$3" && mt_runs_merge "$2" "$3"; then
      if mt_api_merge_untold "$2" && [ "$MT_API_ROUTE" = untold ]; then printf "untold %s" "$MT_API_WHY"; else printf merge; fi
    else printf passed; fi' _ "$MPR_LIB/merge-target.sh" "$2" "$SU" 2>&1 )"
  if [ "$out" = merge ]; then pass; else fail "with no python3, $1 is not judged as the merge it is: $2: $out"; fi
}
nopy_judged 'a plain merge with a redirection and a pipe behind it' 'gh pr merge 7 --squash 2>&1 | tail -3'
nopy_judged 'a plain merge with a quoted subject' 'gh pr merge 7 --squash --subject "Fix the thing"'
# A merge the gates can name beside a folder change no gate follows is refused for the folder
# change, as it is with python3, and not only as a command nothing could read. A push beside one
# is refused as unread: the folder change's sentence says to name the repository in the merge,
# and a push holds none.
nopy_moved() {  # $1 = what, $2 = the form the refusal names, $3 = the command
  local out
  sentence "$SU" "$3"
  case "$SAID" in
    *"beside a folder change no gate follows ($2)"*) pass ;;
    *) fail "control: with python3, $1 is not refused for its folder change: [$SAID]" ;;
  esac
  out="$(nopy_answer "$SU" "$3")"
  case "$out" in
    "untold this command merges beside a folder change no gate follows ($2)"*) pass ;;
    *) fail "with no python3, $1 is not refused for its folder change: $out" ;;
  esac
}
nopy_moved 'a merge behind a pushd to a variable' pushd 'pushd "$X" && gh pr merge 7 --squash'
nopy_moved 'a merge behind a chdir to a variable' chdir 'chdir "$X" && gh pr merge 7 --squash'
nopy_unread 'a push to main behind a pushd to a variable' <<'EOF'
pushd "$X" && git push origin HEAD:main
EOF
nopy_unread 'curl with its name in pieces at the merge endpoint' <<'EOF'
cu"r"l -X PUT https://api.github.com/repos/o/r/pulls/7/merge
EOF
nopy_unread 'curl at a merge endpoint written in pieces' <<'EOF'
curl -X PUT https://api.github.com/repos/o/r/pulls/7/mer"g"e
EOF
nopy_unread 'wget with its name in pieces at the merge endpoint' <<'EOF'
wg"e"t --method=PUT https://api.github.com/repos/o/r/pulls/7/merge
EOF
# What the rule costs, held so a change to it is seen. A command that only names a file it could
# run is refused beside one that runs it, in a sentence that says the file was found by name.
nopy_named() {  # $1 = what, $2 = the command ; let through with python3, refused by name with none
  local out
  sentence "$SU" "$2"
  if [ -z "$SAID" ]; then pass; else fail "control: with python3, $1 is refused: [$SAID]"; fi
  out="$(nopy_answer "$SU" "$2")"
  case "$out" in
    "untold "*"send.sh, which pushes to main"*"$BY_NAME"*"Install python3 and run the command again."*) pass ;;
    *) fail "with no python3, $1 was let through, or refused in a sentence that does not say the file was found by its name: $out" ;;
  esac
}
nopy_named 'cat of a script that pushes to main' 'cat scripts/send.sh'
nopy_named 'chmod of a script that pushes to main' 'chmod +x scripts/send.sh'
# A file that is not executable, in a command with no shell's name in it, cannot be run by it.
printf 'git push origin HEAD:main\n' > "$SU/scripts/notes.txt"
nopy_same passed 'cat of a file that is not executable' <<'EOF'
cat scripts/notes.txt
EOF
nopy_same passed 'a change of folder with no shell and no relative path behind it' <<'EOF'
cd scripts && ls
EOF
# The pass over a text's words is awk's. Where awk gives nothing the text was not read, and the
# command that passes above is refused as unread, not let by.
mkdir -p "$WORK/nopy-noawk"
for t in "$NOPY"/*; do
  [ "${t##*/}" = awk ] || ln -s "$(readlink "$t")" "$WORK/nopy-noawk/${t##*/}"
done
out="$( NOPY="$WORK/nopy-noawk"; nopy_answer "$SU" 'cat scripts/notes.txt' )"
case "$out" in
  "untold "*"$UNREAD"*"could not be read for the files it names"*) pass ;;
  *) fail "with no python3 and no awk, a command whose words nothing read was let through, or refused in other words: $out" ;;
esac
# Refused by the fallback alone, which reads nothing it is not sure of: each of these runs no
# push, and the reading with python3 says so.
nopy_more "a commit whose quoted message holds the word push" <<'EOF'
git commit -m "say push"
EOF
nopy_more "a pair of braces that makes no push" <<'EOF'
git {status,-s}
EOF
nopy_more "a variable beside the word push in a command that names no git" <<'EOF'
echo $HOME push
EOF
# The sentence names what is missing: the reader's file, or a reader that failed.
asked_with() {  # $1 = repository, $2 = command, $3 = the reader's file ; "untold <the sentence>" or "passed", with python3 on PATH
  ( cd "$1" && PS_SHELL_WORDS="$3"
    if mt_is_pr_merge "$2" "$1" && mt_runs_merge "$2" "$1" && mt_api_merge_untold "$2" && [ "$MT_API_ROUTE" = untold ]; then
      printf 'untold %s' "$MT_API_WHY"
    else printf passed; fi ) 2>&1
}
out="$(asked_with "$SU" 'git pu"s"h origin HEAD:main' "$WORK/no-such/shell-words.py")"
case "$out" in
  "untold "*"could not be read: $WORK/no-such/shell-words.py is missing"*"claude-sync pull"*) pass ;;
  *) fail "with python3 and no lib/shell-words.py, a push in pieces is not refused in words that name the missing file: $out" ;;
esac
printf '%s\n' 'import sys' 'sys.exit(1)' > "$WORK/failing-words.py"
out="$(asked_with "$SU" 'git pu"s"h origin HEAD:main' "$WORK/failing-words.py")"
case "$out" in
  "untold "*"could not be read: lib/shell-words.py, which reads a command's words, failed on it"*"Write it in plain words"*) pass ;;
  *) fail "with a reader that fails, a push in pieces is not refused in words that say the reader failed: $out" ;;
esac
out="$(asked_with "$SU" 'git push origin HEAD:main' "$WORK/failing-words.py")"
case "$out" in
  "untold "*'could not be read'*) fail "with a reader that fails, a push to main in plain words was refused as unread: $out" ;;
  "untold "*) pass ;;
  *) fail "with a reader that fails, a push to main in plain words was let through: $out" ;;
esac
# Both rules hold where the reader fails as where there is none, in that sentence's words.
out="$(asked_with "$SU" 'g"h" pr merge 7 --squash' "$WORK/failing-words.py")"
case "$out" in
  "untold "*"could not be read: lib/shell-words.py, which reads a command's words, failed on it"*"whether it merges a pull request is not known"*) pass ;;
  *) fail "with a reader that fails, a gh merge in pieces is not refused in words that say the reader failed: $out" ;;
esac
out="$(asked_with "$SU" 'nice bash scripts/send.sh' "$WORK/failing-words.py")"
case "$out" in
  "untold this command runs the script file "*"send.sh, which pushes to main"*"found by its name standing in the command: lib/shell-words.py, which reads a command's words, failed on it"*) pass ;;
  *) fail "with a reader that fails, a script behind nice is not refused in words that say the reader failed: $out" ;;
esac
# The reader read the command and python3 then failed on the scripts it runs: the cut is reached
# with a reader on hand, and the letters pass is asked there too. This python3 fails only where it
# is handed its program with -c, which is how the walk over the scripts is run.
mkdir -p "$WORK/py-step-fails"
printf '%s\n' '#!/bin/sh' 'for a in "$@"; do [ "$a" = -c ] && exit 1; done' "exec $(command -v python3) \"\$@\"" > "$WORK/py-step-fails/python3"
chmod +x "$WORK/py-step-fails/python3"
out="$( cd "$SU" && PATH="$WORK/py-step-fails:$PATH"
  if mt_is_pr_merge 'nice bash scripts/send.sh' "$SU" && mt_runs_merge 'nice bash scripts/send.sh' "$SU" && mt_api_merge_untold 'nice bash scripts/send.sh' && [ "$MT_API_ROUTE" = untold ]; then
    printf 'untold %s' "$MT_API_WHY"
  else printf passed; fi )"
case "$out" in
  "untold this command runs the script file "*"send.sh, which pushes to main"*"found by its name standing in the command: python3 failed while reading what the command runs"*"See that python3 runs"*) pass ;;
  *) fail "with a python3 that fails on the scripts a command runs, a script behind nice is not refused in words that say so: $out" ;;
esac
out="$(asked_with "$SU" 'echo "summer evening grape"' "$PS_SHELL_WORDS")"
if [ "$out" = passed ]; then pass; else fail "with python3, a quoted text that only holds the letters of a merge apart was refused: $out"; fi

echo "merge-push-route-suite-run: every merge gate the hooks block registers (#4989)"

printf '%s\n' '{"repos":[]}' > "$WORK/registry-none.json"
gate_past_registry() {  # as gate, past the changelog gate's question about this Mac's registry
  ( export CHANGELOG_REGISTRY="$WORK/registry-none.json"; gate "$@" )
}
# This checkout's own suites, the three the issue names: asked about where the suite under test
# stands in a checkout that holds them, which an installed copy of the hooks does not. Two have
# the pass. The third points git at a settings file of its own that holds a rewrite, so it has
# none and its run alone is refused as it was before the pass.
TOP="$(bash "$HOOK_DIR/lib/checkout-root.sh" "$HOOK_DIR/.." 2>/dev/null || true)"
REAL=""; HELD=""
if [ -n "$TOP" ] && [ -f "$TOP/payload/hooks/run-all-tests.sh" ]; then
  for f in payload/hooks/test-payload-write-gate.sh tests/test-payload-secret-scan.sh; do
    [ ! -f "$TOP/$f" ] || REAL="$REAL $f"
  done
  for f in payload/hooks/test-merge-when-ready-line.sh; do
    [ ! -f "$TOP/$f" ] || HELD="$HELD $f"
  done
fi
[ -n "$REAL" ] && [ -n "$HELD" ] || echo "  NOTE: this copy of the hooks stands in no checkout that holds the three suites, so the rows about them did not run"
gate_count=0
while IFS= read -r h; do
  [ -n "$h" ] || continue
  gate_count=$((gate_count + 1))
  for f in $FORMS; do
    out="$(gate_past_registry "$h" "$SU" "bash payload/hooks/test-$f-form.sh")"
    if refused "$out"; then fail "$h refused the run of a suite that pushes by the $f form: $out"; else pass; fi
  done
  out="$(gate_past_registry "$h" "$SU" 'bash payload/hooks/test-dashc-bare.sh')"
  if refused "$out" && holds "$out" "$UNPLACED"; then pass
  else fail "$h did not refuse a suite without the line that pushes in a folder a variable names: $out"; fi
  if holds "$out" "$LINE_SAYS" && holds "$out" "$LINE_WHERE"; then pass
  else fail "$h does not tell a suite without the line which line its run needs: $out"; fi
  out="$(gate_past_registry "$h" "$SU" 'bash payload/hooks/test-line-late.sh')"
  if refused "$out" && holds "$out" "$UNPLACED"; then pass
  else fail "$h did not refuse a suite that sets the variable after its pushes: $out"; fi
  out="$(gate_past_registry "$h" "$SU" 'bash payload/hooks/test-aside-helper.sh')"
  if refused "$out" && holds "$out" "$UNPLACED"; then pass
  else fail "$h did not refuse a suite with the line whose function empties the environment: $out"; fi
  out="$(gate_past_registry "$h" "$SU" 'BASH_ENV=/dev/null bash payload/hooks/test-dashc-form.sh')"
  if refused "$out" && holds "$out" "$UNPLACED"; then pass
  else fail "$h did not refuse a suite run with BASH_ENV set in front of it: $out"; fi
  out="$(gate_past_registry "$h" "$SU" 'bash payload/hooks/test-aside-mid-export.sh')"
  if refused "$out" && holds "$out" "$UNPLACED"; then pass
  else fail "$h did not refuse a suite with the line that exports a name whose end the shell fills in: $out"; fi
  out="$(gate_past_registry "$h" "$SU" 'bash payload/hooks/test-aside-receive-pack.sh')"
  if refused "$out" && holds "$out" "$UNPLACED"; then pass
  else fail "$h did not refuse a suite with the line whose push names a program for the far side: $out"; fi
  out="$(gate_past_registry "$h" "$SU" 'bash payload/hooks/test-byte-cr.sh')"
  if refused "$out" && holds "$out" "$UNPLACED"; then pass
  else fail "$h did not refuse a suite whose line stands behind a carriage return and a #: $out"; fi
  out="$(gate_past_registry "$h" "$SU" 'payload/hooks/test-bang-option.sh')"
  if refused "$out" && holds "$out" "$UNPLACED"; then pass
  else fail "$h did not refuse a suite run by its path whose first line hands bash an option: $out"; fi
  out="$(gate_past_registry "$h" "$SU" 'payload/hooks/test-bang-envs.sh')"
  if refused "$out" && holds "$out" "$UNPLACED"; then pass
  else fail "$h did not refuse a suite run by its path whose first line sets a name for bash through env -S: $out"; fi
  out="$(gate_past_registry "$h" "$SU" 'bash payload/hooks/test-aside-rewrite.sh')"
  if refused "$out" && holds "$out" "$UNPLACED"; then pass
  else fail "$h did not refuse a suite with the line that sends an address to a folder through a rewrite: $out"; fi
  out="$(gate_past_registry "$h" "$SU" 'bash payload/hooks/test-aside-settings-global.sh')"
  if refused "$out" && holds "$out" "$UNPLACED"; then pass
  else fail "$h did not refuse a suite with the line that points git at a settings file of its own: $out"; fi
  out="$(gate_past_registry "$h" "$SU" 'bash payload/hooks/dashc-form.sh')"
  if refused "$out" && holds "$out" "$UNPLACED"; then pass
  else fail "$h did not refuse a script that is no suite and pushes in a folder a variable names: $out"; fi
  if holds "$out" 'GIT_ALLOW_PROTOCOL'; then fail "$h tells a script that is no suite of a line that would not let it run: $out"; else pass; fi
  out="$(gate_past_registry "$h" "$SU" 'bash payload/hooks/args-form.sh')"
  if refused "$out" && holds "$out" "$BRACED"; then pass
  else fail "$h did not refuse a script that is no suite and runs git with its own arguments as the subcommand: $out"; fi
  out="$(gate "$h" "$SU" 'bash payload/hooks/test-lands-kept.sh')"
  if as_merge "$out"; then pass; else fail "$h let through a suite that pushes the branch checked out to main: $out"; fi
  out="$(gate "$h" "$SU" 'bash payload/hooks/test-mixed.sh')"
  if as_merge "$out"; then pass; else fail "$h let through a suite that pushes to main beside a push in a folder a variable names: $out"; fi
done <<< "$merge_gates"
# The three suites themselves, asked of the reader every gate shares and of the gate the refusals
# were reported from: each is long, and each gate reads it whole.
for f in $REAL; do
  nomerge "$TOP" "bash $f" "the run of this checkout's own $f"  # row-may-skip: an installed copy of the hooks stands in no checkout that holds the suite
  out="$(gate_past_registry require-changelog-tag.sh "$TOP" "bash $f")"
  if refused "$out"; then fail "require-changelog-tag.sh refused the run of this checkout's own $f: $out"; else pass; fi  # row-may-skip: an installed copy of the hooks stands in no checkout that holds the suite
done
for f in $HELD; do
  kept_back "$TOP" "bash $f" "the run of this checkout's own $f"  # row-may-skip: an installed copy of the hooks stands in no checkout that holds the suite
  if holds "$MT_API_WHY" "$ASIDE_SAYS"; then pass; else fail "this checkout's own $f is not told what its file holds: [$MT_API_WHY]"; fi  # row-may-skip: an installed copy of the hooks stands in no checkout that holds the suite
done
if [ "$gate_count" -ge 2 ]; then pass; else fail "control: fewer than two merge gates were found to ask, so the rows above are about one gate: [$merge_gates]"; fi
case "$merge_gates" in *require-changelog-tag.sh*) pass ;; *) fail "control: the hooks block lists no require-changelog-tag.sh as a merge gate, the gate the refusals were reported from: [$merge_gates]" ;; esac

mpr_harness_result
