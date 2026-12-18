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
# (bash and its path, or the path alone), and one whose commands could put the variable aside (an
# env that empties the environment, an exec -c, an unset of a name the shell fills in): the line
# then sets nothing, or nothing that lasts.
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
nomerge "$SU" './payload/hooks/test-args-form.sh' "a suite run by its path"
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
unset GIT_ALLOW_PROTO""COL
EOF
aside_far continued "unsets the variable, its name split over a line's end," <<'EOF'
unset GIT_ALLOW_\
PROTOCOL
EOF
aside_far loop "unsets every GIT_ name in a loop" <<'EOF'
for v in "${!GIT_@}"; do unset "$v"; done
EOF
aside_far unset-braces "unsets names a pair of braces builds" <<'EOF'
unset GIT_ALLOW_{PROTOCOL,OTHER}
EOF
aside unexport "takes a name a command prints out of the environment" <<EOF
( export -n \$(compgen -e | grep ALLOW); $FAR )
EOF
aside_far declare "takes a built name out of the environment with declare" <<'EOF'
n=GIT_ALLOW
declare +x "${n}_PROTOCOL"
EOF
aside_far export-built "exports a built name with another value" <<'EOF'
n=GIT_ALLOW
export "${n}_PROTOCOL=file:https"
EOF
aside_far read-built "reads another value into a built name" <<'EOF'
n=GIT_ALLOW
read -r "${n}_PROTOCOL" <<< file:https
EOF
aside_far printf-built "prints another value into a built name" <<'EOF'
n=GIT_ALLOW
printf -v "${n}_PROTOCOL" '%s' file:https
EOF
aside_far trap "unsets the variable in a trap" <<'EOF'
trap 'unset GIT_ALLOW_PROTO""COL' DEBUG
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
n=GIT_ALLOW
env -u "${n}_PROTOCOL" git -C "$T/w" push https://127.0.0.1:9/x.git main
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
n=GIT_ALLOW
env -- "${n}_PROTOCOL=file:https" git -C "$T/w" push https://127.0.0.1:9/x.git main
EOF
kept_suite "$SU/payload/hooks/test-aside-args.sh" <<'EOF'
git_q() { git -C "$1" "${@:2}" >/dev/null 2>&1; }
clean() { env -i PATH="$PATH" "$@"; }
unset GIT_ALLOW_PROTO""COL
git_q "$R" push -q https://127.0.0.1:9/x.git main
EOF
kept_back "$SU" 'bash payload/hooks/test-aside-args.sh' "a suite with the line that pushes by the args form and unsets the variable by a split name"
kept_suite "$SU/payload/hooks/test-aside-args-bash-c.sh" <<'EOF'
git_q() { git -C "$1" "${@:2}" >/dev/null 2>&1; }
env -i PATH="$PATH" bash -c 'git -C "$1" "${@:2}"' _ "$R" push -q https://127.0.0.1:9/x.git main
EOF
kept_back "$SU" 'bash payload/hooks/test-aside-args-bash-c.sh' "a suite with the line whose args form runs inside a bash -c under env -i"
# A NUL byte in a name is dropped by the shell as it reads the file.
{ printf '%s\n%s\n' "$LOCAL" "$FIX"; printf 'unset GIT_ALLOW_\0PROTOCOL\n%s\n' "$FAR"; } > "$SU/payload/hooks/test-aside-nul.sh"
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

echo "merge-push-route-suite-run: a push typed as a command (#4989)"

lands "$SU" 'git -C "$X" push origin HEAD:main' 'cannot be read before the command runs' "a push typed with git -C to a variable, in a checkout that carries the runner,"
lands "$SU" 'bash payload/hooks/test-dashc-form.sh; git push origin HEAD:main' 'the default branch' "a push to main typed behind the run of a suite"
nomerge "$SU" 'git push origin feature' "control: a branch pushed to its own name, typed in the checkout that carries the runner"

echo "merge-push-route-suite-run: with nothing to read the script by (#4989)"

if PATH="$NOPY" "$NOPY/bash" -c 'command -v python3 >/dev/null 2>&1'; then
  fail "the bare directory still reaches a python3, so nothing here measures its absence"
else pass; fi
# The three forms that push. The crude cut finds no push in the args form, in a suite or out of
# one, so its answer says nothing about a suite.
for f in dashc origin cd; do
  out="$(nopy_answer "$SU" "bash payload/hooks/test-$f-form.sh")"
  case "$out" in
    "untold "*) pass ;;
    *) fail "with no python3, the run of a suite that pushes by the $f form was let through unread: $out" ;;
  esac
done

echo "merge-push-route-suite-run: every merge gate the hooks block registers (#4989)"

printf '%s\n' '{"repos":[]}' > "$WORK/registry-none.json"
gate_past_registry() {  # as gate, past the changelog gate's question about this Mac's registry
  ( export CHANGELOG_REGISTRY="$WORK/registry-none.json"; gate "$@" )
}
# This checkout's own suites, the three the issue names: asked about where the suite under test
# stands in a checkout that holds them, which an installed copy of the hooks does not.
TOP="$(bash "$HOOK_DIR/lib/checkout-root.sh" "$HOOK_DIR/.." 2>/dev/null || true)"
REAL=""
if [ -n "$TOP" ] && [ -f "$TOP/payload/hooks/run-all-tests.sh" ]; then
  for f in payload/hooks/test-merge-when-ready-line.sh payload/hooks/test-payload-write-gate.sh tests/test-payload-secret-scan.sh; do
    [ ! -f "$TOP/$f" ] || REAL="$REAL $f"
  done
fi
[ -n "$REAL" ] || echo "  NOTE: this copy of the hooks stands in no checkout that holds the three suites, so the rows about them did not run"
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
if [ "$gate_count" -ge 2 ]; then pass; else fail "control: fewer than two merge gates were found to ask, so the rows above are about one gate: [$merge_gates]"; fi
case "$merge_gates" in *require-changelog-tag.sh*) pass ;; *) fail "control: the hooks block lists no require-changelog-tag.sh as a merge gate, the gate the refusals were reported from: [$merge_gates]" ;; esac

mpr_harness_result
