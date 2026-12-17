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
mkdir -p "$WORK/loose"

# The four forms the refused suites push by, each written to folder $1 under the name $2 gives it.
write_forms() {  # $1 = a folder, $2 = what stands in front of each file's name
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
}
FORMS="dashc origin cd args"
write_forms "$SU/payload/hooks" test-
write_forms "$SU/tests" test-
write_forms "$SU/payload/hooks" ""
write_forms "$SU/notes" test-
write_forms "$NR/payload/hooks" test-
write_forms "$WORK/loose" test-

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
script "$SU/payload/hooks/test-beneath.sh" <<'EOF'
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
in_script "$SU" 'bash payload/hooks/test-lands.sh' 'feature' "a suite that pushes the branch checked out to main,"
script "$SU/payload/hooks/test-lands-dashc.sh" <<EOF
git -C $SU push origin feature:main
EOF
in_script "$WORK" "bash $SU/payload/hooks/test-lands-dashc.sh" 'feature' "a suite that pushes a branch to main by git -C to a folder written out,"
script "$SU/payload/hooks/test-lands-under-cd.sh" <<EOF
T="\$(mktemp -d)"
cd "\$T" && git -C $SU push origin feature:main
EOF
in_script "$WORK" "bash $SU/payload/hooks/test-lands-under-cd.sh" 'a push that can reach main' "a suite that pushes a branch to main by git -C to a folder written out, after a cd a variable names,"
script "$SU/payload/hooks/test-own-name.sh" <<'EOF'
git push -u origin HEAD
EOF
nomerge "$SU" 'bash payload/hooks/test-own-name.sh' "control: a suite that pushes the branch checked out to its own name"
script "$SU/payload/hooks/test-mixed.sh" <<'EOF'
T="$(mktemp -d)"
git -C "$T/work" push -q origin main
git push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-mixed.sh' "$UNPLACED" "a suite that pushes to main in its own checkout beside a push in a folder a variable names,"
script "$SU/payload/hooks/test-subst.sh" <<'EOF'
git -C "$(git rev-parse --show-toplevel)" push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-subst.sh' "$UNPLACED" "a suite whose push names its folder by a command it runs,"
script "$SU/payload/hooks/test-subst-cd.sh" <<'EOF'
cd "$(git rev-parse --show-toplevel)" && git push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-subst-cd.sh' "$UNPLACED" "a suite whose push stands behind a cd to what a command prints,"
script "$SU/payload/hooks/test-subst-tick.sh" <<'EOF'
git -C "`pwd`" push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-subst-tick.sh' "$UNPLACED" "a suite whose push names its folder by a command in backquotes,"
# A folder under a name the shell itself sets was there before the suite ran, and so was the
# folder the suite's own file stands in.
for n in HOME PWD OLDPWD; do
  printf 'git -C "$%s/su" push origin HEAD:main\n' "$n" > "$SU/payload/hooks/test-shell-name.sh"
  in_script "$SU" 'bash payload/hooks/test-shell-name.sh' "$UNPLACED" "a suite whose push names a folder under $n by git -C,"
  printf 'cd "${%s}" && git push origin HEAD:main\n' "$n" > "$SU/payload/hooks/test-shell-name.sh"
  in_script "$SU" 'bash payload/hooks/test-shell-name.sh' "$UNPLACED" "a suite whose push stands behind a cd to $n written in braces,"
done
script "$SU/payload/hooks/test-own-folder.sh" <<'EOF'
cd "${BASH_SOURCE%/*}/../.." && git push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-own-folder.sh' "$UNPLACED" "a suite whose push stands behind a cd worked out from BASH_SOURCE,"
script "$SU/payload/hooks/test-own-folder-zero.sh" <<'EOF'
git -C "${0%/*}/../.." push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-own-folder-zero.sh' "$UNPLACED" "a suite whose push names a folder worked out from its own name,"
script "$SU/payload/hooks/test-under-written.sh" <<EOF
sub=payload
cd $SU
cd "\$sub" && git push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-under-written.sh' "$UNPLACED" "a suite whose push stands behind a cd a variable names beneath a folder written out,"
script "$SU/payload/hooks/test-under-written-dashc.sh" <<EOF
sub=payload
git -C "$SU/\$sub" push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-under-written-dashc.sh' "$UNPLACED" "a suite whose push names by git -C a folder a variable names beneath one written out,"
script "$SU/payload/hooks/test-gone.sh" <<EOF
cd $WORK/no-such-folder
git push origin feature:main
EOF
in_script "$SU" 'bash payload/hooks/test-gone.sh' "$UNPLACED" "a suite whose push stands behind a cd to a folder written out that is not there,"
script "$SU/payload/hooks/test-two.sh" <<EOF
git -C $SU push origin feature
git -C $NR push origin feature:main
EOF
in_script "$SU" 'bash payload/hooks/test-two.sh' "$UNPLACED" "a suite that pushes in two repositories written out,"
script "$SU/payload/hooks/test-pair.sh" <<'EOF'
git {push,origin,feature:main}
EOF
in_script "$SU" 'bash payload/hooks/test-pair.sh' "$BRACED" "a suite whose push is made by a pair of braces the shell expands,"
script "$SU/payload/hooks/test-pair-after.sh" <<'EOF'
git "${x}"{push,} origin feature:main
EOF
in_script "$SU" 'bash payload/hooks/test-pair-after.sh' 'cannot be read' "a suite whose subcommand of git is a variable and a pair of braces,"
script "$SU/payload/hooks/test-trap.sh" <<'EOF'
T="$(mktemp -d)"
trap 'git push origin HEAD:main' EXIT
git -C "$T/work" push -q origin main
EOF
in_script "$SU" 'bash payload/hooks/test-trap.sh' 'inside a trap' "a suite whose push to main is written inside a trap,"
script "$SU/payload/hooks/test-gitdir.sh" <<EOF
GIT_DIR=$SU/.git git push origin HEAD:main
EOF
in_script "$SU" 'bash payload/hooks/test-gitdir.sh' 'GIT_DIR' "a suite whose push names its repository by GIT_DIR,"
# The word is put together here, so no line of this file is the command it tests.
printf 'gh pr %s 7 --squash\n' "mer""ge" > "$SU/payload/hooks/test-merges.sh"
if mt_runs_merge 'bash payload/hooks/test-merges.sh' "$SU" && holds "$MT_ROUTE_WHY" "merges a pull request"; then pass
else fail "a suite that merges a pull request was not read as a merge inside a script: $MT_ROUTE_WHY"; fi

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
  out="$(gate_past_registry "$h" "$SU" 'bash payload/hooks/dashc-form.sh')"
  if refused "$out" && holds "$out" "$UNPLACED"; then pass
  else fail "$h did not refuse a script that is no suite and pushes in a folder a variable names: $out"; fi
  out="$(gate_past_registry "$h" "$SU" 'bash payload/hooks/args-form.sh')"
  if refused "$out" && holds "$out" "$BRACED"; then pass
  else fail "$h did not refuse a script that is no suite and runs git with its own arguments as the subcommand: $out"; fi
  out="$(gate "$h" "$SU" 'bash payload/hooks/test-lands.sh')"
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
