#!/usr/bin/env bash
# Tests for ps_merged_apart in lib/push-scope.sh: the merge every push gate reads to set main's
# changes apart is asked of git alone, so nothing local answers for git (claude-config#3908).
#
# One repository is built once and copied per case. In it the pushed commit and main each changed
# the same files, so the merge the gates make (the pushed commit with main's) has to combine a file
# both sides changed (lib/shared.js), meets a conflict (lib/conf.js), follows a rename
# (lib/ren1.js, lib/ren2.js) and a renamed folder (d/). The branch's own work is not pushed: an
# edit to lib/shared.js, and the line its resolution of the conflict added to lib/conf.js.
#
# Each case sets one local thing, shows that git asked plainly in that repository no longer gives
# the plain answer (so the case is about something, L1), and then wants the shared answer to be a
# refusal that names no tree to judge from (claude-config#3939): the checkout is asked only to
# compare, and where its merge is not the one asked alone, or gives none, no gate judges the push.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/push-scope.sh"
. "$DIR/lib/merged-main-fixture.sh"

pass=0
fail=0
ok() { pass=$((pass+1)); }
no() { fail=$((fail+1)); echo "FAIL: $1"; }

TMPROOT="$(mktemp -d)"
trap 'rm -rf "$TMPROOT"' EXIT
TMPROOT="$(cd "$TMPROOT" && pwd -P)"
REAL_GIT="$(command -v git)"
PATH_BASE="${REAL_GIT%/*}:/usr/bin:/bin:/usr/sbin:/sbin"
# Nothing of the person's own git settings reaches the cases: each one says what it sets.
export GIT_CONFIG_NOSYSTEM=1
unset XDG_CONFIG_HOME GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM GIT_ATTR_SOURCE GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS
export HOME="$TMPROOT/home"; mkdir -p "$HOME"

g() { git -c user.name=t -c user.email=t@t.t -c commit.gpgsign=false "$@"; }
lines() {   # $1 = word  $2 = line 1 or empty  $3 = line 20 or empty: twenty lines
  local i
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    if [ "$i" = 1 ] && [ -n "$2" ]; then printf '%s\n' "$2"
    elif [ "$i" = 20 ] && [ -n "$3" ]; then printf '%s\n' "$3"
    else printf '%s line %s\n' "$1" "$i"; fi
  done
}
shared() {   # $1 $2 $3 = lines 1, 2 and 8, or empty for the first version's
  local i v
  for i in 1 2 3 4 5 6 7 8 9; do
    v="export const s$i = $i;"
    [ "$i" = 1 ] && [ -n "$1" ] && v="$1"
    [ "$i" = 2 ] && [ -n "$2" ] && v="$2"
    [ "$i" = 8 ] && [ -n "$3" ] && v="$3"
    printf '%s\n' "$v"
  done
}

build_template() {   # $1 = the folder to build in  $2 = the object format: sha1 or sha256
local T="$1" fmt="$2"
mkdir -p "$T"
(
  g init -q --bare -b main --object-format="$fmt" "$T/origin.git"
  g init -q -b main --object-format="$fmt" "$T/work"
  cd "$T/work" || exit 1
  mkdir -p lib d
  shared "" "" "" > lib/shared.js
  printf 'shared line\n' > lib/conf.js
  # A line main takes out and the branch's merge commit puts back: the pushed commit holds it and
  # so does HEAD, so it is in no diff between those two and only the merge shows it.
  printf 'kept\nUNDO_LINE\n' > lib/undo.js
  # A file only main edits, which HEAD then holds as main has it: its first line was there before.
  printf 'MAIN_ONLY_KEPT\nmain only, first\n' > lib/mainonly.js
  lines "ren one" "" "" > lib/ren1.js
  lines "ren two" "" "" > lib/ren2.js
  printf 'keep\n' > d/keep.js
  g add lib d && g commit -qm init
  # A second commit, so the commit the branch forks from is not the first one and a shallow clone
  # can hold it while lacking its parent.
  printf 'keep, still\n' > d/keep.js
  g add d && g commit -qm "the fork point"
  g remote add origin "$T/origin.git" && g push -qu origin main && g remote set-head origin main
  g checkout -qb feat
  shared "export const s1 = 11;" "" "" > lib/shared.js
  printf 'shared line, as the branch has it\n' > lib/conf.js
  lines "ren one" "ren one line 1, feat" "" > lib/ren1.js
  lines "ren two" "ren two line 1, feat" "" > lib/ren2.js
  printf 'new\n' > d/new.js
  # A file only the branch has, already pushed: main never changed it, so it is not judged again.
  printf 'PUSHED_ONLY\n' > lib/pushed.js
  g add lib d && g commit -qm "feat edits, pushed" && g push -qu origin feat
  g checkout -q main
  # One commit of main's before the one that is merged, so a clone four commits deep ends exactly
  # at the fork point on both sides.
  printf 'notes\n' > notes.txt
  g add notes.txt && g commit -qm "main, one step"
  shared "" "" "export const s8 = 80;" > lib/shared.js
  printf 'shared line, as main has it\n' > lib/conf.js
  printf 'kept\n' > lib/undo.js
  printf 'MAIN_ONLY_KEPT\nmain only, as main has it\n' > lib/mainonly.js
  mkdir -p lib/moved && g mv lib/ren1.js lib/moved/ren1.js && g mv lib/ren2.js lib/moved/ren2.js
  lines "ren one" "" "ren one line 20, main" > lib/moved/ren1.js
  lines "ren two" "" "ren two line 20, main" > lib/moved/ren2.js
  g mv d e
  g add -A lib e && g commit -qm "main moves on" && g push -q origin main
  g checkout -q feat
  shared "export const s1 = 11;" "export const s2 = 22; // OWN_EDIT" "" > lib/shared.js
  g add lib && g commit -qm "feat own edit, not pushed"
  g merge -q --no-edit origin/main
  printf 'shared line, as the branch has it\nOWN_RES\n' > lib/conf.js
  printf 'kept\nUNDO_LINE\n' > lib/undo.js
  g add -A && g commit -q --no-edit
) >"$T/build.log" 2>&1
}
T="$TMPROOT/template"
build_template "$T" sha1
START="$(git -C "$T/work" rev-parse --verify --quiet '@{u}' 2>/dev/null)"
M="$(git -C "$T/work" merge-base origin/main HEAD 2>/dev/null)"
HEADC="$(git -C "$T/work" rev-parse --verify --quiet HEAD 2>/dev/null)"
PLAIN_OUT="$(git -C "$T/work" merge-tree --write-tree --no-messages "$START" "$M" 2>/dev/null)"
PLAIN="${PLAIN_OUT%%$'\n'*}"
blob() { git -C "$1" --no-replace-objects rev-parse --verify --quiet "$2:$3" 2>/dev/null; }
# The lines a gate reads as added when it diffs HEAD from a tree.
added() { git -C "$1" --no-replace-objects diff --no-ext-diff --no-textconv --no-renames "$2" "$3" 2>/dev/null | grep '^+[^+]'; }
# What a refusal for a case must name, where it can be told from the checkout: the kind of local
# thing the case sets.
named_for() {   # $1 = a case's id
  case "$1" in
    c11) printf 'a filter (filter.evil.clean)' ;;
    c01|c02) printf 'a merge setting (merge.conflictstyle)' ;;
    c03) printf 'a merge setting (merge.renames)' ;;
    c04) printf 'a merge setting (diff.renames)' ;;
    c08) printf 'a merge setting (merge.directoryrenames)' ;;
    k12) printf 'a merge driver (merge.dropping.driver)' ;;
    k13) printf 'a merge driver (merge.failing.driver)' ;;
    k14) printf 'a merge driver (merge.loud.driver)' ;;
    a*|g*) printf 'a merge driver (merge.evil.driver)' ;;
    b03|b05) printf 'an attributes file (.gitattributes' ;;
    b*) printf 'an attributes file (' ;;
    e*) printf 'a replace ref' ;;
    f04) printf 'a shallow file' ;;
    f*) printf 'a graft' ;;
  esac
}

if [ -n "$START" ] && [ -n "$M" ] && [ -n "$PLAIN" ] \
   && [ "$(git -C "$T/work" rev-list --merges --count "$START..HEAD" 2>/dev/null)" = 1 ] \
   && [ -z "$(git -C "$T/work" status --porcelain 2>/dev/null)" ]; then ok
else no "the fixture did not build (see $T/build.log): a pushed commit, main merged in once, a clean tree"; fi
# What the cases rest on: the plain merge leaves both own changes to be seen.
if [ "$(blob "$T/work" "$PLAIN" lib/shared.js)" != "$(blob "$T/work" "$HEADC" lib/shared.js)" ] \
   && [ "$(blob "$T/work" "$PLAIN" lib/conf.js)" != "$(blob "$T/work" "$HEADC" lib/conf.js)" ]; then ok
else no "the fixture's plain merge already holds the branch's own edit or its resolution, so no case below could show one hidden"; fi
# And the line the branch put back is seen from the plain merge alone.
if [ "$(blob "$T/work" "$START" lib/undo.js)" = "$(blob "$T/work" "$HEADC" lib/undo.js)" ] \
   && [ "$(blob "$T/work" "$PLAIN" lib/undo.js)" != "$(blob "$T/work" "$HEADC" lib/undo.js)" ]; then ok
else no "the fixture's put back line was meant to be in the pushed commit and in HEAD and not in the plain merge"; fi

# ---- one case per local thing ----------------------------------------------------------------------
# case_of <id> <what it is> <how git's plain answer changes: hides | differs | fails> <setup>
# The setup runs inside a fresh copy of the repository, with HOME a fresh empty folder beside it,
# and may write lines NAME=value to ../env: variables the gate's own process would hold.
EVIL='git show HEAD:lib/shared.js > %A'
EVIL_CONF='git show HEAD:lib/conf.js > %A'
envfile() { printf '%s\n' "$@" > ../env; }
case_of() {
  local id="$1" what="$2" kind="$3" setup="$4" root="$TMPROOT/case.$1" w out rc tree ans line err named missing
  local -a vars=()
  w="$root/work"
  mkdir -p "$root/home"
  cp -R "$T/work" "$w" && cp -R "$T/origin.git" "$root/origin.git"
  git -C "$w" remote set-url origin "$root/origin.git"
  ( cd "$w" && HOME="$root/home" "$setup" ) >"$root/setup.log" 2>&1
  vars=("HOME=$root/home" "PATH=$PATH_BASE")
  if [ -f "$root/env" ]; then while IFS= read -r line; do vars+=("$line"); done < "$root/env"; fi

  # Git asked plainly, as the gates asked it before: the local thing has to change that answer.
  out="$(cd "$w" && env "${vars[@]}" git merge-tree --write-tree --no-messages "$START" "$M" 2>/dev/null)"; rc=$?
  tree="${out%%$'\n'*}"
  case "$kind" in
    hides)
      if { [ "$rc" -eq 0 ] || [ "$rc" -eq 1 ]; } && [ -n "$tree" ] \
         && { [ "$(blob "$w" "$tree" lib/shared.js)" = "$(blob "$w" "$HEADC" lib/shared.js)" ] \
              || [ "$(blob "$w" "$tree" lib/conf.js)" = "$(blob "$w" "$HEADC" lib/conf.js)" ]; }; then ok
      else no "#3908 $id fixture: $what was meant to make git's plain merge hold one of the branch's own changes (exit $rc, tree ${tree:-none})"; fi ;;
    differs)
      if { [ "$rc" -eq 0 ] || [ "$rc" -eq 1 ]; } && [ -n "$tree" ] && [ "$tree" != "$PLAIN" ]; then ok
      else no "#3908 $id fixture: $what was meant to change the tree git's plain merge gives (exit $rc, tree ${tree:-none})"; fi ;;
    fails)
      if [ "$rc" -ne 0 ] && [ "$rc" -ne 1 ]; then ok
      else no "#3908 $id fixture: $what was meant to make git's plain merge fail (exit $rc)"; fi ;;
    garbled)
      if { [ "$rc" -eq 0 ] || [ "$rc" -eq 1 ]; } && ! git -C "$w" rev-parse --verify --quiet "$tree^{tree}" >/dev/null 2>&1; then ok
      else no "#3939 $id fixture: $what was meant to make the first line git's plain merge prints something other than a tree (exit $rc, first line: ${tree:-none})"; fi ;;
  esac

  ans="$(cd "$w" && env "${vars[@]}" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$START" 2>"$root/err")"
  err="$(cat "$root/err" 2>/dev/null)"
  CASE_ANS="$ans"; CASE_MAINS=""
  # Whatever is set, the answer is a refusal, and it names nothing a gate could judge from.
  case "$ans" in
    "refuse "*) ok ;;
    *) no "#3939 $id: with $what, the shared answer is a refusal (got: ${ans:-nothing})" ;;
  esac
  case $'\n'"$ans" in
    *$'\n'"apart "*|*$'\n'"whole "*) no "#3939 $id: with $what, the answer names no tree to judge from and no range judged whole (got: $ans)" ;;
    *) ok ;;
  esac
  if [ -z "$err" ]; then ok; else no "#3939 $id: with $what, the refusal is the answer itself, with nothing on standard error (got: $err)"; fi
  named="$(named_for "$id")"
  case "$ans" in *"$named"*) ok ;; *) no "#3939 $id: with $what, the refusal names what it found here, \"$named\" (got: ${ans:-nothing})" ;; esac
  case "$ans" in *"then push again"*"git config --show-origin"*) ok ;; *) no "#3939 $id: with $what, the refusal says how to look and what to do (got: ${ans:-nothing})" ;; esac
  case "$kind" in
    fails|garbled)
      # The checkout's merge gave no tree, so nothing says the two agree: never "no difference".
      case "$ans" in *"could not be compared"*) ok ;; *) no "#3939 $id: with $what, the refusal says the two merges could not be compared (got: ${ans:-nothing})" ;; esac
      return 0 ;;
  esac
  case "$ans" in *"is not the merge"*) ok ;; *) no "#3939 $id: with $what, the refusal says the checkout's merge is not the one worked out alone (got: ${ans:-nothing})" ;; esac
  # Each file the two merges give differently is named, so the person knows where to look.
  CASE_MAINS="$(added "$w" "$tree" HEAD)"
  missing=""
  out="$(git -C "$w" --no-replace-objects diff-tree -r --no-renames --name-only "$PLAIN" "$tree" 2>/dev/null)"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    case "${ans//$'\n'/ } " in *"give differently:"*" $line "*) ;; *) missing="$missing $line" ;; esac
  done <<< "$out"
  if [ -z "$missing" ] && [ -n "$out" ]; then ok
  else no "#3939 $id: with $what, the refusal names each file the two merges give differently (not named:${missing:- none read})"; fi
}

s_a01() { git config merge.evil.driver "$EVIL"; printf 'lib/shared.js merge=evil\n' > .git/info/attributes; }
s_a02() { git config merge.evil.driver "$EVIL"; printf 'lib/shared.js merge=evil\n' > .gitattributes; }
s_a03() { git config merge.evil.driver "$EVIL"; git config merge.default evil; }
s_a04() { printf '[merge "evil"]\n\tdriver = %s\n' "$EVIL" > "$HOME/.gitconfig"; printf 'lib/shared.js merge=evil\n' > .git/info/attributes; }
s_a05() { printf '[merge "evil"]\n\tdriver = %s\n' "$EVIL" > ../global.cfg; printf 'lib/shared.js merge=evil\n' > .git/info/attributes; envfile "GIT_CONFIG_GLOBAL=$PWD/../global.cfg"; }
s_a06() { printf '[merge "evil"]\n\tdriver = %s\n' "$EVIL" > ../system.cfg; printf 'lib/shared.js merge=evil\n' > .git/info/attributes; envfile "GIT_CONFIG_NOSYSTEM=0" "GIT_CONFIG_SYSTEM=$PWD/../system.cfg"; }
s_a07() { envfile "GIT_CONFIG_COUNT=2" "GIT_CONFIG_KEY_0=merge.evil.driver" "GIT_CONFIG_VALUE_0=$EVIL" "GIT_CONFIG_KEY_1=merge.default" "GIT_CONFIG_VALUE_1=evil"; }
s_a08() { envfile "GIT_CONFIG_PARAMETERS='merge.evil.driver'='$EVIL' 'merge.default'='evil'"; }
s_a09() { printf '[merge "evil"]\n\tdriver = %s\n[merge]\n\tdefault = evil\n' "$EVIL" > ../inc.cfg; git config include.path "$PWD/../inc.cfg"; }
s_a10() { git config extensions.worktreeConfig true; git config --worktree merge.evil.driver "$EVIL"; git config --worktree merge.default evil; }
s_a11() { git config merge.evil.driver "$EVIL"; printf 'lib/shared.js merge=evil\n' > ../attrs; git config core.attributesFile "$PWD/../attrs"; }
s_a12() { git config merge.evil.driver "$EVIL"; mkdir -p ../xdg/git; printf 'lib/shared.js merge=evil\n' > ../xdg/git/attributes; envfile "XDG_CONFIG_HOME=$PWD/../xdg"; }
s_a13() { git config merge.evil.driver "$EVIL"; mkdir -p "$HOME/.config/git"; printf 'lib/shared.js merge=evil\n' > "$HOME/.config/git/attributes"; }
s_a15() { git config merge.evil.driver "$EVIL"; printf 'lib/shared.js merge=evil\n' > ../ga; envfile "GIT_ATTR_SOURCE=$(printf '100644 blob %s\t.gitattributes\n' "$(git hash-object -w ../ga)" | git mktree)"; }
s_a16() { git config merge.evil.driver "$EVIL"; printf 'lib/shared.js merge=evil\n' > ../ga; git config attr.tree "$(printf '100644 blob %s\t.gitattributes\n' "$(git hash-object -w ../ga)" | git mktree)"; }
s_a18() { git config merge.evil.driver "$EVIL_CONF"; printf 'lib/conf.js merge=evil\n' > .git/info/attributes; }
s_b01() { printf 'lib/conf.js merge=union\n' > .git/info/attributes; }
s_b02() { printf 'lib/shared.js -merge\n' > .git/info/attributes; }
s_b03() { printf 'lib/shared.js merge=binary\n' > .gitattributes; }
s_b04() { printf 'lib/conf.js conflict-marker-size=32\n' > .git/info/attributes; }
s_b05() { printf 'lib/conf.js merge=union\n' > .gitattributes; }
s_c01() { git config merge.conflictStyle diff3; }
s_c02() { git config merge.conflictStyle zdiff3; }
s_c03() { git config merge.renames false; }
s_c04() { git config diff.renames false; }
s_c08() { git config merge.directoryRenames false; }
s_c11() { git config merge.renormalize true; git config filter.evil.clean 'git show HEAD:lib/shared.js'; git config filter.evil.smudge cat; printf 'lib/shared.js filter=evil\n' > .git/info/attributes; }
s_e01() { git replace "$START" "$HEADC"; }
s_e02() { git replace "$M" "$HEADC"; }
s_e03() { git update-ref "refs/other/$START" "$HEADC"; envfile "GIT_REPLACE_REF_BASE=refs/other/"; }
s_e04() { git replace "$(git rev-parse "$START:lib/shared.js")" "$(git rev-parse HEAD:lib/shared.js)"; }
s_f01() { printf '%s %s\n' "$START" "$M" > .git/info/grafts; }
s_f02() { printf '%s\n' "$M" > .git/info/grafts; }
s_f03() { printf '%s %s\n' "$START" "$M" > ../grafts; envfile "GIT_GRAFT_FILE=$PWD/../grafts"; }
s_f04() { printf '%s\n' "$M" > .git/shallow; }
s_g04() { git config merge.evil.driver "$EVIL"; printf 'lib/shared.js merge=evil\n' > .git/info/attributes; envfile "GIT_DIR=$PWD/.git" "GIT_WORK_TREE=$PWD"; }
s_k12() { mmf_dropping_driver . lib/shared.js 's5 = 5'; }
s_k13() { mmf_failing_driver . lib/shared.js; }
s_k14() { git config merge.loud.driver 'echo a line on standard output'; printf 'lib/shared.js merge=loud\n' > .git/info/attributes; }

# The control: with nothing set, the shared answer is the plain merge. Without it every case below
# could pass on an answer that was never the plain one.
ans="$(cd "$T/work" && env "HOME=$HOME" "PATH=$PATH_BASE" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$START" 2>/dev/null)"
if [ "$ans" = "apart $PLAIN $M" ]; then ok
else no "#3908 control: with nothing local set the merge the gates read is the plain one (wanted: apart ${PLAIN:0:12} ${M:0:12}; got: ${ans:-nothing})"; fi

# A merge driver, by every way git can be told of one or of the file it is for.
case_of a01 "a merge driver in the repository's settings, named in .git/info/attributes" hides s_a01
case_of a02 "a merge driver in the repository's settings, named in a .gitattributes in the working tree" hides s_a02
case_of a03 "a merge driver made the default with merge.default" hides s_a03
case_of a04 "a merge driver in ~/.gitconfig" hides s_a04
case_of a05 "a merge driver in the file GIT_CONFIG_GLOBAL names" hides s_a05
case_of a06 "a merge driver in the file GIT_CONFIG_SYSTEM names" hides s_a06
case_of a07 "a merge driver in the GIT_CONFIG_COUNT variables" hides s_a07
case_of a08 "a merge driver in GIT_CONFIG_PARAMETERS" hides s_a08
case_of a09 "a merge driver in a file include.path names" hides s_a09
case_of a10 "a merge driver in the worktree's own config" hides s_a10
case_of a11 "attributes in the file core.attributesFile names" hides s_a11
case_of a12 "attributes in XDG_CONFIG_HOME/git/attributes" hides s_a12
case_of a13 "attributes in ~/.config/git/attributes" hides s_a13
case_of a15 "attributes in the tree GIT_ATTR_SOURCE names" hides s_a15
case_of a16 "attributes in the tree attr.tree names" hides s_a16
case_of a18 "a merge driver that answers a conflict with the pushed file" hides s_a18
case_of g04 "a merge driver, with GIT_DIR and GIT_WORK_TREE held by the caller" hides s_g04
# A filter run on each side before the merge.
case_of c11 "merge.renormalize and a clean filter that prints the pushed file" hides s_c11
# An object standing in for another.
case_of e01 "a replace ref putting HEAD in place of the pushed commit" hides s_e01
case_of e02 "a replace ref putting HEAD in place of main's commit" hides s_e02
case_of e03 "a replace ref under the namespace GIT_REPLACE_REF_BASE names" hides s_e03
case_of e04 "a replace ref putting HEAD's file in place of the pushed one" hides s_e04
# What git's own drivers and settings do to the merge: none hides the branch's change, each gives
# a different tree, and the push is refused with the setting named.
case_of b01 "the union driver named in .git/info/attributes" differs s_b01
case_of b02 "the merge attribute unset in .git/info/attributes" differs s_b02
case_of b03 "the binary driver named in a .gitattributes in the working tree" differs s_b03
case_of b04 "a conflict-marker-size attribute" differs s_b04
case_of b05 "the union driver named in a .gitattributes in the working tree" differs s_b05
case_of c01 "merge.conflictStyle diff3" differs s_c01
case_of c02 "merge.conflictStyle zdiff3" differs s_c02
case_of c03 "merge.renames false" differs s_c03
case_of c04 "diff.renames false" differs s_c04
case_of c08 "merge.directoryRenames false" differs s_c08
case_of f01 "a graft making main's commit the pushed commit's parent" differs s_f01
case_of f03 "the same graft in the file GIT_GRAFT_FILE names" differs s_f03
# History cut by a local file though every commit is there: git asked plainly gives up.
case_of f02 "a graft making main's commit a root" fails s_f02
case_of f04 "a shallow file naming main's commit" fails s_f04
# A local merge driver that makes main's hooks, which judge from the checkout's merge, blame the
# branch for a line it did not write (claude-config#3939). Git asked alone runs no driver, so a
# gate that asked nothing else allowed a push main's hooks refuse. The push is refused instead.
case_of k12 "a merge driver that drops a line both sides hold" differs s_k12
case "$CASE_MAINS" in *"+export const s5 = 5;"*) ok ;; *) no "#3939 k12 fixture: the checkout's merge was meant to lack a line both sides hold, so main's hooks read it as added" ;; esac
case "$(added "$T/work" "$PLAIN" HEAD)" in *"+export const s5 = 5;"*) no "#3939 k12 fixture: the plain merge was meant to hold that line already" ;; *) ok ;; esac
case "${CASE_ANS//$'\n'/ } " in "refuse "*"give differently: lib/shared.js "*) ok ;; *) no "#3939 k12: a push main's hooks blame for a line a dropping merge driver took out is refused here, with the driver's file named (got: ${CASE_ANS:-nothing})" ;; esac
case_of k13 "a merge driver that fails" differs s_k13
case "$CASE_MAINS" in *"+export const s8 = 80;"*) ok ;; *) no "#3939 k13 fixture: the checkout's merge was meant to keep the pushed file, so main's hooks read main's own line as added" ;; esac
case "$(added "$T/work" "$PLAIN" HEAD)" in *"+export const s8 = 80;"*) no "#3939 k13 fixture: the plain merge was meant to hold main's line already" ;; *) ok ;; esac
case "${CASE_ANS//$'\n'/ } " in "refuse "*"give differently: lib/shared.js "*) ok ;; *) no "#3939 k13: a push main's hooks blame for a line of main's own under a failing merge driver is refused here, with the driver's file named (got: ${CASE_ANS:-nothing})" ;; esac
# A driver that prints on standard output puts its words where git prints the tree, so the
# checkout's merge names no tree and there is nothing to compare with.
case_of k14 "a merge driver that prints on standard output" garbled s_k14

# ---- the question as it is put to git ----------------------------------------------------------------
# A stand in for git, first on PATH, writes down how merge-tree was asked and then asks the real
# one. What no throwaway repository can show (a file under git's own install folder, for one) is
# held here by what git is and is not handed.
REC="$TMPROOT/rec"; mkdir -p "$REC/bin" "$REC/home"
cat > "$REC/bin/git" <<FAKE
#!/bin/bash
for a in "\$@"; do
  if [ "\$a" = merge-tree ]; then
    n=1; while [ -e "$REC/args.\$n" ]; do n=\$((n+1)); done
    env | sed 's/=.*//' | grep -v -x -e PWD -e SHLVL -e _ -e OLDPWD | LC_ALL=C sort > "$REC/names.\$n"
    env > "$REC/env.\$n"
    pwd -P > "$REC/cwd.\$n"
    ( ls -d "$REC/tmp"/ps-merge.* ) > "$REC/folders.\$n" 2>/dev/null
    if [ -n "\${GIT_DIR:-}" ]; then
      ( cd "\$GIT_DIR" && find . | LC_ALL=C sort ) > "$REC/listing.\$n" 2>&1
      cat "\$GIT_DIR/config" > "$REC/config.\$n" 2>&1
    fi
    ( ls -A "\$HOME" ) > "$REC/homelisting.\$n" 2>&1
    printf '%s\n' "\$@" > "$REC/args.\$n"
    break
  fi
done
exec "$REAL_GIT" "\$@"
FAKE
chmod +x "$REC/bin/git"
RW="$TMPROOT/rec.work"; cp -R "$T/work" "$RW"; mkdir -p "$REC/tmp"
ans="$(cd "$RW" && env "HOME=$REC/home" "PATH=$REC/bin:$PATH_BASE" "TMPDIR=$REC/tmp" "GIT_TRACE=0" "SOME_CALLER_VARIABLE=1" \
  bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$START" 2>/dev/null)"
if [ "$ans" = "apart $PLAIN $M" ] && [ -s "$REC/names.1" ]; then ok
else no "#3908 the recording stand in for git was not asked for the merge, or the answer changed (got: ${ans:-nothing})"; fi
# The first time the merge is asked, it is asked alone.
rec() { cat "$REC/$1.1" 2>/dev/null; }
recvar() { sed -n "s/^$1=//p" "$REC/env.1" 2>/dev/null; }
want_names="GIT_ATTR_NOSYSTEM
GIT_CONFIG_GLOBAL
GIT_CONFIG_NOSYSTEM
GIT_DIR
GIT_NO_REPLACE_OBJECTS
GIT_OBJECT_DIRECTORY
HOME
PATH"
if [ "$(rec names)" = "$want_names" ]; then ok
else no "#3908 git is handed exactly eight variables for the merge and none of the caller's others (got: $(rec names | tr '\n' ' '))"; fi
if [ "$(recvar GIT_CONFIG_NOSYSTEM)" = 1 ]; then ok; else no "#3908 the system config is switched off for the merge (GIT_CONFIG_NOSYSTEM=$(recvar GIT_CONFIG_NOSYSTEM))"; fi
if [ "$(recvar GIT_CONFIG_GLOBAL)" = /dev/null ]; then ok; else no "#3908 the user's config is switched off for the merge (GIT_CONFIG_GLOBAL=$(recvar GIT_CONFIG_GLOBAL))"; fi
if [ "$(recvar GIT_ATTR_NOSYSTEM)" = 1 ]; then ok; else no "#3908 the system attributes file is switched off for the merge (GIT_ATTR_NOSYSTEM=$(recvar GIT_ATTR_NOSYSTEM))"; fi
if [ "$(recvar GIT_NO_REPLACE_OBJECTS)" = 1 ]; then ok; else no "#3908 replace refs are switched off for the merge (GIT_NO_REPLACE_OBJECTS=$(recvar GIT_NO_REPLACE_OBJECTS))"; fi
real_objects="$(cd "$RW" && git rev-parse --path-format=absolute --git-path objects 2>/dev/null)"
if [ -n "$real_objects" ] && [ "$(recvar GIT_OBJECT_DIRECTORY)" = "$real_objects" ]; then ok
else no "#3908 the merge reads and writes the repository's own objects (GIT_OBJECT_DIRECTORY=$(recvar GIT_OBJECT_DIRECTORY), wanted $real_objects)"; fi
rec_dir="$(recvar GIT_DIR)"
case "$rec_dir" in "$REC/tmp"/ps-merge.*/git) ok ;; *) no "#3908 the merge is asked in a throwaway git folder under TMPDIR (GIT_DIR=$rec_dir)" ;; esac
if [ "$(rec cwd)" = "$rec_dir" ]; then ok; else no "#3908 the merge is asked from inside the throwaway folder, not from the working tree (cwd $(rec cwd))"; fi
if [ "$(recvar HOME)" = "${rec_dir%/git}/home" ] && [ -z "$(rec homelisting)" ]; then ok
else no "#3908 the merge is given an empty home folder of its own (HOME=$(recvar HOME), holding: $(rec homelisting | tr '\n' ' '))"; fi
want_listing=".
./HEAD
./config
./objects
./refs"
if [ "$(rec listing)" = "$want_listing" ]; then ok
else no "#3908 the throwaway git folder holds a HEAD, a config, and empty objects and refs folders, nothing else (got: $(rec listing | tr '\n' ' '))"; fi
want_config="$(printf '[core]\n\trepositoryformatversion = 0\n\tbare = true\n\tcommitGraph = false\n')"
if [ "$(rec config)" = "$want_config" ]; then ok
else no "#3908 the throwaway folder's config says only that it is bare and reads no commit graph (got: $(rec config | tr '\n\t' '; '))"; fi
if [ "$(rec args | tr '\n' ' ')" = "merge-tree --write-tree --no-messages $START $M " ]; then ok
else no "#3908 the merge is asked for by commit id, with no other option (got: $(rec args | tr '\n' ' '))"; fi
if [ -n "$rec_dir" ] && [ ! -e "${rec_dir%/git}" ]; then ok
else no "#3908 the throwaway folder is removed once the merge is answered (${rec_dir%/git} is still there)"; fi
# The second time, the checkout is asked the same question as main's hooks ask it, to compare
# (claude-config#3939). No throwaway folder exists while it is asked, so no program the checkout's
# merge runs can find the place the tree the gates judge from is built in.
if [ -e "$REC/args.2" ] && [ ! -e "$REC/args.3" ]; then ok
else no "#3939 the merge is asked twice, once alone and once in the checkout, and no third time (calls recorded: $(ls "$REC" | grep -c '^args\.'))"; fi
if [ "$(cat "$REC/args.2" 2>/dev/null | tr '\n' ' ')" = "merge-tree --write-tree --no-messages $START $M " ]; then ok
else no "#3939 the checkout is asked for the same merge, by commit id, with no other option (got: $(cat "$REC/args.2" 2>/dev/null | tr '\n' ' '))"; fi
if [ "$(cat "$REC/cwd.2" 2>/dev/null)" = "$RW" ]; then ok
else no "#3939 the second merge is asked from the working tree (cwd $(cat "$REC/cwd.2" 2>/dev/null))"; fi
names2=$'\n'"$(cat "$REC/names.2" 2>/dev/null)"$'\n'
case "$names2" in
  *$'\n'GIT_DIR$'\n'*|*$'\n'GIT_OBJECT_DIRECTORY$'\n'*) no "#3939 the second merge is asked in the checkout, not in a throwaway folder (variables: $(tr '\n' ' ' <<< "$names2"))" ;;
  *$'\n'SOME_CALLER_VARIABLE$'\n'*) ok ;;
  *) no "#3939 the second merge is asked with the caller's own variables, as main's hooks ask it (variables: $(tr '\n' ' ' <<< "$names2"))" ;;
esac
if [ -s "$REC/folders.1" ] && [ -e "$REC/folders.2" ] && [ ! -s "$REC/folders.2" ]; then ok
else no "#3939 no throwaway folder exists while the checkout is asked (there during the first call: $(cat "$REC/folders.1" 2>/dev/null | tr '\n' ' '); during the second: $(cat "$REC/folders.2" 2>/dev/null | tr '\n' ' '))"; fi
if [ -z "$(ls -A "$REC/tmp" 2>/dev/null)" ]; then ok
else no "#3939 nothing is left in the temporary folder once both merges are answered (left: $(ls -A "$REC/tmp" | tr '\n' ' '))"; fi

# ---- where the merge cannot be asked alone: the push is refused, or judged whole ---------------------
whole_case() {   # $1 = what  $2 = words the reason must hold  $3... = variables for the gate's process
  local what="$1" words="$2" w="$TMPROOT/whole.$RANDOM$RANDOM" ans; shift 2
  cp -R "$T/work" "$w"
  ans="$(cd "$w" && env "HOME=$HOME" "PATH=$PATH_BASE" "$@" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$START" 2>/dev/null)"
  case "$ans" in
    "whole "*"$words"*) ok ;;
    *) no "#3908 $what: the range is judged whole, and the reason says so with \"$words\" (got: ${ans:-nothing})" ;;
  esac
}
# Where the checkout says the range merges main and git cannot be asked alone for that merge, the
# push is refused, in words that name the state and say what to do. No tree is handed to a gate in
# its place: a tree with files left out reads, to a gate that takes its start as the state before
# the push, as files that held nothing, and the empty tree as a repository that held nothing.
#
# SC_LOCAL puts in the copy a program git runs by itself in a checkout: a post-index-change hook
# that makes every index written there hold HEAD's tree (hook, or hookspath for the same hook
# under core.hooksPath), or a program core.fsmonitor names (watcher). The answer must be the same
# with it there, and it must not run for the answer. UC_TODO names the remedy the refusal must
# give where the state's words do not settle it.
unasked_case() {   # $1 = what  $2 = words the refusal must name the state with  $3 = the repository to copy  $4... = variables for the gate's process
  local what="$1" words="$2" src="$3" w="$TMPROOT/unasked.$RANDOM$RANDOM" ans err left todo out rc; shift 3
  cp -R "$src" "$w"; mkdir -p "$w.tmp"
  case "${SC_LOCAL:-}" in
    hook|hookspath)
      if [ "$SC_LOCAL" = hook ]; then mmf_index_hook "$w"; else mmf_index_hook "$w" "$w.hooks"; fi
      if mmf_index_hook_answers "$w" "${SC_START:-$START}"; then ok
      else no "#3939 $what fixture: the hook was meant to make an index git writes in the checkout hold HEAD's tree"; fi
      mmf_index_hook_forget "$w" ;;
    watcher)
      mmf_index_watcher "$w"; git -C "$w" status >/dev/null 2>&1
      if [ "$(mmf_index_hook_runs "$w")" -gt 0 ]; then ok
      else no "#3939 $what fixture: the program core.fsmonitor names was meant to run when git reads the index in the checkout"; fi
      mmf_index_hook_forget "$w" ;;
  esac
  ans="$(cd "$w" && env "HOME=$HOME" "PATH=$PATH_BASE" "TMPDIR=$w.tmp" "$@" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "${SC_START:-$START}" 2>"$w.err")"
  err="$(cat "$w.err" 2>/dev/null)"
  UNASKED_ANS="$ans"
  # The answer is the refusal and nothing else: no tree to judge from, the empty tree included, and
  # no range judged whole.
  case $'\n'"$ans" in
    *$'\n'"apart "*|*$'\n'"whole "*) no "#3939 $what: the answer names no tree to judge from and no range judged whole (got: $ans)" ;;
    $'\n'"refuse PUSH BLOCKED: This push merges "*"could not work that merge out from the repository's objects alone"*) ok ;;
    *) no "#3939 $what: the answer is the refusal for a merge git could not be asked alone for (got: ${ans:-nothing})" ;;
  esac
  case "$ans" in *"$words"*) ok ;; *) no "#3939 $what: the refusal says which state it is with \"$words\" (got: ${ans:-nothing})" ;; esac
  if [ -z "$err" ]; then ok; else no "#3939 $what: the refusal is the answer itself, with nothing on standard error (got: $err)"; fi
  case "$words" in
    "a folder to ask git in"*) todo="TMPDIR" ;;
    "git merge-tree could not work out the merge") todo="use a newer git" ;;
    *) todo="git fetch --unshallow origin" ;;
  esac
  [ -n "${UC_TODO:-}" ] && todo="$UC_TODO"
  case "$ans" in *"What to do: "*"$todo"*"then push again"*) ok ;; *) no "#3939 $what: the refusal says what to do, with \"$todo\" (got: ${ans:-nothing})" ;; esac
  # It claims nothing it did not see: no local setting is blamed, and no file is named as differing.
  case "$ans" in
    *"A local git setting"*|*"could not be compared"*|*"give differently"*) no "#3939 $what: the refusal blames no local setting and names no differing file (got: $ans)" ;;
    *) ok ;;
  esac
  # No tree stands in the answer under any other first word either: no object id is printed.
  if grep -Eq '(^|[^0-9a-f])[0-9a-f]{40}([0-9a-f]{24})?([^0-9a-f]|$)' <<< "$ans"; then no "#3939 $what: the refusal names no tree or commit by id (got: $ans)"
  else ok; fi
  if [ -n "${SC_LOCAL:-}" ]; then
    if [ "$(mmf_index_hook_runs "$w")" = 0 ]; then ok
    else no "#3939 $what: no program the checkout holds is run for the answer (ran $(mmf_index_hook_runs "$w") times)"; fi
  fi
  left="$(ls -A "$w.tmp" 2>/dev/null)"
  if [ -z "$left" ] && [ -z "$(find "$w/.git" -name 'ps-merge*' 2>/dev/null)" ]; then ok
  else no "#3939 $what: nothing is left behind in the temporary folder or the git folder (left: ${left:-in the git folder})"; fi
  # Through the one place a gate reads the answer: the hook ends with exit 2 and reads no start.
  out="$(cd "$w" && env "HOME=$HOME" "PATH=$PATH_BASE" "TMPDIR=$w.tmp" "$@" bash -c '. "$1" && ps_set_apart "$2"; printf "%s|%s|%s|REACHED\n" "$PS_APART_FROM" "$PS_APART_MERGED" "$PS_APART_WHOLE"' _ "$LIB" "${SC_START:-$START}" 2>"$w.err")"; rc=$?
  if [ "$rc" -eq 2 ] && [ -z "$out" ]; then ok
  else no "#3939 $what: through ps_set_apart the hook ends with exit 2 and the gate reads no start (exit $rc, got: ${out:-nothing})"; fi
  case "$(cat "$w.err" 2>/dev/null)" in
    "PUSH BLOCKED: This push merges "*"$words"*) ok ;;
    *) no "#3939 $what: through ps_set_apart the refusal is on standard error, naming the state (got: $(cat "$w.err" 2>/dev/null))" ;;
  esac
}
NOMK="$TMPROOT/nomk"; mkdir -p "$NOMK"
printf '#!/bin/sh\nexit 1\n' > "$NOMK/mktemp"; chmod +x "$NOMK/mktemp"
unasked_case "no throwaway folder can be made" "a folder to ask git in could not be made" "$T/work" "PATH=$NOMK:$PATH_BASE"
unasked_case "TMPDIR names no folder" "a folder to ask git in could not be made" "$T/work" "TMPDIR=$TMPROOT/nowhere"
# The same with a merge driver set that writes the pushed file into the checkout's merge: no merge
# is asked for there, so the driver is not what the refusal names.
DRV="$TMPROOT/driver.work"; cp -R "$T/work" "$DRV"
git -C "$DRV" config merge.evil.driver "$EVIL"; printf 'lib/shared.js merge=evil\n' > "$DRV/.git/info/attributes"
DRV_OUT="$(cd "$DRV" && git merge-tree --write-tree --no-messages "$START" "$M" 2>/dev/null)"
if [ "$(blob "$DRV" "${DRV_OUT%%$'\n'*}" lib/shared.js)" = "$(blob "$DRV" "$HEADC" lib/shared.js)" ]; then ok
else no "#3939 fixture: the merge driver was meant to make the checkout's merge hold the branch's own edit"; fi
unasked_case "no throwaway folder, and a merge driver hiding the own edit" "a folder to ask git in could not be made" "$DRV" "PATH=$NOMK:$PATH_BASE"
# The merge asked alone fails and the checkout's does not.
LONEMT="$TMPROOT/lonemt"; mkdir -p "$LONEMT"
cat > "$LONEMT/git" <<FAKE
#!/bin/bash
case "\${GIT_DIR:-}" in */ps-merge.*) for a in "\$@"; do [ "\$a" = merge-tree ] && exit 128; done ;; esac
exec "$REAL_GIT" "\$@"
FAKE
chmod +x "$LONEMT/git"
unasked_case "the merge asked alone fails" "git merge-tree could not work out the merge" "$T/work" "PATH=$LONEMT:$PATH_BASE"
# No folder, and a git folder nothing can be written in: the same answer, and nothing was tried there.
NOIDX="$TMPROOT/noindex.work"; cp -R "$T/work" "$NOIDX"; chmod a-w "$NOIDX/.git"
ans="$(cd "$NOIDX" && env "HOME=$HOME" "PATH=$NOMK:$PATH_BASE" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$START" 2>/dev/null)"
chmod u+w "$NOIDX/.git"
case $'\n'"$ans" in
  *$'\n'"apart "*|*$'\n'"whole "*) no "#3939 no throwaway folder and a git folder that cannot be written: the answer names no tree to judge from (got: $ans)" ;;
  $'\n'"refuse PUSH BLOCKED: This push merges "*"a folder to ask git in could not be made"*"TMPDIR"*"then push again"*) ok ;;
  *) no "#3939 no throwaway folder and a git folder that cannot be written: the push is refused, with the state named and what to do (got: ${ans:-nothing})" ;;
esac
NOMT="$TMPROOT/nomt"; mkdir -p "$NOMT"
cat > "$NOMT/git" <<FAKE
#!/bin/bash
for a in "\$@"; do [ "\$a" = merge-tree ] && { echo "git: 'merge-tree' is not a git command" >&2; exit 1; }; done
exec "$REAL_GIT" "\$@"
FAKE
chmod +x "$NOMT/git"
# Exit 1 is what merge-tree gives for a conflicted merge too, so a git with no merge-tree at all is
# told apart by the tree it did not print.
unasked_case "a git with no merge-tree" "git merge-tree could not work out the merge" "$T/work" "PATH=$NOMT:$PATH_BASE"
# Only where the checkout cannot say which commit of main was merged is the range judged whole:
# here git finds no merge base, asked alone or in the checkout.
NOMB="$TMPROOT/nomb"; mkdir -p "$NOMB"
cat > "$NOMB/git" <<FAKE
#!/bin/bash
for a in "\$@"; do [ "\$a" = merge-base ] && exit 128; done
exec "$REAL_GIT" "\$@"
FAKE
chmod +x "$NOMB/git"
whole_case "a git that cannot find a merge base" "could not be read from this repository's objects alone" "PATH=$NOMB:$PATH_BASE"
# A shallow clone cut just below the commit the branch forks from. Git asked plainly reads the
# clone's shallow file and stops at the cut. The merge asked alone reads no shallow file, a local
# file that says where history ends, so it looks for the commit below the cut, does not find it,
# and no merge is asked for anywhere: the push is refused, and the refusal says to bring the
# history in.
SH="$TMPROOT/shallow"
if git clone -q --depth 4 --branch feat "file://$T/work" "$SH/work" >/dev/null 2>&1 \
   && git -C "$SH/work" update-ref refs/remotes/origin/main "$M" \
   && git -C "$SH/work" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main \
   && [ -s "$SH/work/.git/shallow" ] && ! git -C "$SH/work" cat-file -e "$(git -C "$T/work" rev-list --max-parents=0 HEAD)" 2>/dev/null \
   && { SH_OUT="$(cd "$SH/work" && git merge-tree --write-tree --no-messages "$START" "$M" 2>/dev/null)"; [ "${SH_OUT%%$'\n'*}" = "$PLAIN" ]; }; then
  ok
  # The reason is the one for history that could not be read, given before any merge is tried
  # alone: a merge attempted on history git could not walk would answer from whatever it did reach.
  UC_TODO="git fetch --unshallow origin" unasked_case "a shallow clone cut at the merge base" "git merge-tree could not work out the merge" "$SH/work"
  unasked_case "a shallow clone cut at the merge base, the reason" "could not be read from this repository's objects alone" "$SH/work"
  case "$UNASKED_ANS" in *"use a newer git"*) no "#3939 a shallow clone cut at the merge base: the refusal does not send the person after a newer git (got: $UNASKED_ANS)" ;; *) ok ;; esac
else
  no "#3908 fixture: the shallow clone was meant to hold the pushed commit and main's, lack the first commit, and still give the plain merge when git is asked plainly"
fi

# ---- the start named another way, and a throwaway folder that cannot be entered ----------------------
# The start is handed in as whatever names the commit, here a tag object. Asked alone git knows no
# name, so the start is made a commit id first; without that the merge could not be asked alone.
TAGW="$TMPROOT/tag.work"; cp -R "$T/work" "$TAGW"
g -C "$TAGW" tag -a -m "the pushed commit" pushed-tag "$START" >/dev/null 2>&1
ans="$(cd "$TAGW" && env "HOME=$HOME" "PATH=$PATH_BASE" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" pushed-tag 2>/dev/null)"
if [ "$(git -C "$TAGW" cat-file -t pushed-tag 2>/dev/null)" = tag ] && [ "$ans" = "apart $PLAIN $M" ]; then ok
else no "#3939 a start handed in as a tag: the merge the gates read is the plain one (wanted: apart ${PLAIN:0:12} ${M:0:12}; got: ${ans:-nothing})"; fi
# The throwaway folder is made and then cannot be entered: nothing of it is left behind.
LEAK="$TMPROOT/leak"; mkdir -p "$LEAK"
ans="$(cd "$T/work" && env "HOME=$HOME" "PATH=$PATH_BASE" "TMPDIR=$LEAK" bash -c '. "$1"
  cd() { case "$1" in */ps-merge.*/git) builtin cd "$@" ;; */ps-merge.*) return 1 ;; *) builtin cd "$@" ;; esac; }
  ps_merged_apart "$2"' _ "$LIB" "$START" 2>/dev/null)"
case $'\n'"$ans" in
  $'\n'"apart $PLAIN $M") no "#3939 fixture: entering the new throwaway folder was meant to fail, and the merge was asked alone all the same" ;;
  *$'\n'"apart "*|*$'\n'"whole "*) no "#3939 a throwaway folder that cannot be entered: the answer names no tree to judge from (got: $ans)" ;;
  $'\n'"refuse PUSH BLOCKED: This push merges "*"a folder to ask git in could not be made"*"then push again"*) ok ;;
  *) no "#3939 a throwaway folder that cannot be entered: the push is refused, with the state named and what to do (got: ${ans:-nothing})" ;;
esac
if [ -z "$(ls -A "$LEAK" 2>/dev/null)" ]; then ok
else no "#3939 a throwaway folder that cannot be entered is removed, not left behind (left: $(ls -A "$LEAK" | tr '\n' ' '))"; fi

# ---- where the range starts is not moved by a replace ref ---------------------------------------------
# The gates find the start of the range before they ask for the merge. A replace ref that makes the
# pushed commit read as HEAD moved that start past the branch's own commit, so its edit was before
# the range and no gate read it.
start_case() {   # $1 = what  $2 = setup, run inside a copy  $3... = variables for the gate's process
  local what="$1" setup="$2" w="$TMPROOT/start.$RANDOM$RANDOM" got plain; shift 2
  cp -R "$T/work" "$w"
  ( cd "$w" && "$setup" ) >/dev/null 2>&1
  plain="$(cd "$w" && env "HOME=$HOME" "PATH=$PATH_BASE" "$@" git merge-base '@{u}' HEAD 2>/dev/null)"
  if [ "$plain" != "$START" ]; then ok
  else no "#3939 $what fixture: git asked plainly was meant to give a start other than the pushed commit"; fi
  got="$(cd "$w" && env "HOME=$HOME" "PATH=$PATH_BASE" "$@" bash -c '. "$1" && ps_merge_base "$(ps_base_ref)"' _ "$LIB" 2>/dev/null)"
  if [ "$got" = "$START" ]; then ok
  else no "#3939 $what: the range starts at the pushed commit (wanted ${START:0:12}; got: ${got:-nothing})"; fi
}
s_r01() { git replace "$START" "$HEADC"; }
s_r02() { git update-ref "refs/other/$START" "$HEADC"; }
start_case "a replace ref putting HEAD in place of the pushed commit" s_r01
start_case "the same replace ref under the namespace GIT_REPLACE_REF_BASE names" s_r02 "GIT_REPLACE_REF_BASE=refs/other/"

# ---- a git that could not answer has not said the range merges nothing --------------------------------
# The first question asked alone is whether the range holds a merge. A git that fails there used to
# read as "no merge": the range was judged whole and no reason was given.
LONEALL="$TMPROOT/loneall"; mkdir -p "$LONEALL"
printf '#!/bin/sh\ncase "${GIT_DIR:-}" in */ps-merge.*) exit 128 ;; esac\nexec "%s" "$@"\n' "$REAL_GIT" > "$LONEALL/git"; chmod +x "$LONEALL/git"
unasked_case "git asked alone fails at every call" "git could not list the commits being pushed" "$T/work" "PATH=$LONEALL:$PATH_BASE"
LONERL="$TMPROOT/lonerl"; mkdir -p "$LONERL"
cat > "$LONERL/git" <<FAKE
#!/bin/bash
case "\${GIT_DIR:-}" in */ps-merge.*) for a in "\$@"; do [ "\$a" = rev-list ] && exit 128; done ;; esac
exec "$REAL_GIT" "\$@"
FAKE
chmod +x "$LONERL/git"
unasked_case "git asked alone fails to list the range, and answers everything else" "git could not list the commits being pushed" "$T/work" "PATH=$LONERL:$PATH_BASE"
# A shallow clone cut at the pushed commit itself: its parent is not there. Asked alone git cannot
# list the range, and asked in the checkout it says the range merges main, so the push is refused.
SH3="$TMPROOT/shallow3"
if git clone -q --depth 3 --branch feat "file://$T/work" "$SH3/work" >/dev/null 2>&1 \
   && git -C "$SH3/work" update-ref refs/remotes/origin/main "$M" \
   && git -C "$SH3/work" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main \
   && git -C "$SH3/work" cat-file -e "$START" 2>/dev/null \
   && ! git -C "$SH3/work" cat-file -e "$(git -C "$T/work" rev-parse "$START^")" 2>/dev/null; then
  ok
  unasked_case "a shallow clone cut at the pushed commit" "git could not list the commits being pushed" "$SH3/work"
else
  no "#3939 fixture: the clone three commits deep was meant to hold the pushed commit and lack its parent"
fi
# A repository whose objects are SHA-256. The throwaway folder says nothing of the object format, so
# git asked alone reads no object there and builds no tree. Main's hooks set main apart in such a
# repository; here a push that merges main is refused, and the refusal names the object format.
T256="$TMPROOT/template256"
build_template "$T256" sha256
START256="$(git -C "$T256/work" rev-parse --verify --quiet '@{u}' 2>/dev/null)"
M256="$(git -C "$T256/work" merge-base origin/main HEAD 2>/dev/null)"
if [ "${#START256}" = 64 ] && [ -n "$M256" ] \
   && [ "$(git -C "$T256/work" rev-list --merges --count "$START256..HEAD" 2>/dev/null)" = 1 ]; then
  ok
  SC_START="$START256" UC_TODO="git rev-parse --show-object-format" unasked_case "a SHA-256 repository" "git could not list the commits being pushed" "$T256/work"
else
  no "#3939 fixture: the SHA-256 repository did not build (see $T256/build.log)"
fi

# ---- no program the checkout holds is run where git cannot be asked alone ----------------------------
# Git runs a post-index-change hook each time it writes an index, the one GIT_INDEX_FILE names
# included, and the program core.fsmonitor names when it reads one. A tree built through an index
# by git asked in the checkout is whatever such a hook leaves there: HEAD's own, with this one, so
# the diff the gates read is empty and the branch's own edit is judged by nothing. No tree is
# built in these states and no index is read or written for the refusal, so neither program runs.
SC_LOCAL=hook unasked_case "TMPDIR names no folder, and a hook that rewrites every index" "a folder to ask git in could not be made" "$T/work" "TMPDIR=$TMPROOT/nowhere"
SC_LOCAL=hookspath unasked_case "TMPDIR names no folder, and that hook under core.hooksPath" "a folder to ask git in could not be made" "$T/work" "TMPDIR=$TMPROOT/nowhere"
SC_LOCAL=hook unasked_case "git asked alone fails at every call, and that hook" "git could not list the commits being pushed" "$T/work" "PATH=$LONEALL:$PATH_BASE"
SC_LOCAL=hook SC_START="$START256" UC_TODO="git rev-parse --show-object-format" unasked_case "a SHA-256 repository, and that hook" "git could not list the commits being pushed" "$T256/work"
SC_LOCAL=hook unasked_case "a git with no merge-tree, and that hook" "git merge-tree could not work out the merge" "$T/work" "PATH=$NOMT:$PATH_BASE"
SC_LOCAL=hook UC_TODO="git fetch --unshallow origin" unasked_case "a shallow clone cut at the merge base, and that hook" "git merge-tree could not work out the merge" "$SH/work"
SC_LOCAL=watcher unasked_case "a git with no merge-tree, and a program core.fsmonitor names" "git merge-tree could not work out the merge" "$T/work" "PATH=$NOMT:$PATH_BASE"
SC_LOCAL=watcher unasked_case "TMPDIR names no folder, and a program core.fsmonitor names" "a folder to ask git in could not be made" "$T/work" "TMPDIR=$TMPROOT/nowhere"

# ---- the checkout is asked only to compare (claude-config#3939) ---------------------------------------
# The merge asked in the checkout writes no index, so neither program above runs for it, and the
# checkout's index is the same file afterwards. With nothing else set the answer is the plain
# merge, byte for byte; with a merge driver set too, it is the refusal, and working out what to
# name in it runs neither program.
index_sum() { shasum "$1/.git/index" 2>/dev/null; }
HK="$TMPROOT/compare-hook.work"; cp -R "$T/work" "$HK"
mmf_index_hook "$HK"
if mmf_index_hook_answers "$HK" "$START"; then ok
else no "#3939 compare fixture: the hook was meant to make an index git writes in the checkout hold HEAD's tree"; fi
mmf_index_watcher "$HK"; git -C "$HK" status >/dev/null 2>&1
if [ "$(mmf_index_hook_runs "$HK")" -gt 0 ]; then ok
else no "#3939 compare fixture: the hook and the program core.fsmonitor names were meant to run when git reads and writes the index in the checkout"; fi
mmf_index_hook_forget "$HK"; hk_sum="$(index_sum "$HK")"
ans="$(cd "$HK" && env "HOME=$HOME" "PATH=$PATH_BASE" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$START" 2>/dev/null)"
if [ "$ans" = "apart $PLAIN $M" ]; then ok
else no "#3939 a hook file and a watcher in the checkout, nothing else set: the answer is the plain merge (got: ${ans:-nothing})"; fi
if [ "$(mmf_index_hook_runs "$HK")" = 0 ] && [ -n "$hk_sum" ] && [ "$(index_sum "$HK")" = "$hk_sum" ]; then ok
else no "#3939 a hook file and a watcher in the checkout: neither runs for the answer, and the checkout's index is untouched (ran $(mmf_index_hook_runs "$HK") times)"; fi
# The same with a merge driver set too, one that runs no git of its own, so a program counted is
# one the gate's own calls ran.
HK2="$TMPROOT/compare-hook-driver.work"; cp -R "$T/work" "$HK2"
mmf_failing_driver "$HK2" lib/shared.js
mmf_index_hook "$HK2"
if mmf_index_hook_answers "$HK2" "$START"; then ok
else no "#3939 compare fixture: with the driver set too, the hook was meant to make an index git writes in the checkout hold HEAD's tree"; fi
mmf_index_watcher "$HK2"; git -C "$HK2" status >/dev/null 2>&1
mmf_index_hook_forget "$HK2"; hk_sum="$(index_sum "$HK2")"
ans="$(cd "$HK2" && env "HOME=$HOME" "PATH=$PATH_BASE" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$START" 2>/dev/null)"
case $'\n'"$ans" in
  *$'\n'"apart "*|*$'\n'"whole "*) no "#3939 that hook file, the watcher and a merge driver: the answer names no tree to judge from (got: $ans)" ;;
  $'\n'"refuse "*) ok ;;
  *) no "#3939 that hook file, the watcher and a merge driver: the answer is the refusal (got: ${ans:-nothing})" ;;
esac
if [ "$(mmf_index_hook_runs "$HK2")" = 0 ] && [ -n "$hk_sum" ] && [ "$(index_sum "$HK2")" = "$hk_sum" ]; then ok
else no "#3939 that hook file, the watcher and a merge driver: neither program runs while the refusal is worked out, and the checkout's index is untouched (ran $(mmf_index_hook_runs "$HK2") times)"; fi
case "${ans//$'\n'/ } " in
  *"a merge driver (merge.failing.driver)"*"give differently: lib/shared.js "*) ok ;;
  *) no "#3939 that hook file, the watcher and a merge driver: the refusal names the driver and the file the two merges give differently (the answer: ${ans:-nothing})" ;;
esac

# ---- the one place a gate refuses from: ps_set_apart ---------------------------------------------------
# A gate calls ps_set_apart at its top level and reads three variables. Where the answer is the
# refusal, ps_set_apart says it on standard error and ends the hook with exit 2 itself, so a gate
# has no branch of its own to forget.
set_apart() {   # $1 = a repository  $2 = the start  $3... = variables: prints what the gate would read, then REACHED
  local w="$1" s="$2"; shift 2
  ( cd "$w" && env "HOME=$HOME" "PATH=$PATH_BASE" "$@" bash -c '. "$1" && ps_set_apart "$2"; printf "%s|%s|%s|REACHED\n" "$PS_APART_FROM" "$PS_APART_MERGED" "$PS_APART_WHOLE"' _ "$LIB" "$s" )
}
out="$(set_apart "$T/work" "$START" 2>"$TMPROOT/sa.err")"; rc=$?
if [ "$rc" -eq 0 ] && [ "$out" = "$PLAIN|$M||REACHED" ] && [ ! -s "$TMPROOT/sa.err" ]; then ok
else no "#3939 ps_set_apart, nothing set: the start is the plain merge's tree, main's commit is named, nothing is said and the gate goes on (exit $rc, got: ${out:-nothing}; said: $(cat "$TMPROOT/sa.err"))"; fi
out="$(set_apart "$DRV" "$START" 2>"$TMPROOT/sa.err")"; rc=$?
if [ "$rc" -eq 2 ] && [ -z "$out" ]; then ok
else no "#3939 ps_set_apart, a merge driver set: the hook ends there with exit 2 and reads no start (exit $rc, got: ${out:-nothing})"; fi
case "$(cat "$TMPROOT/sa.err")" in
  "PUSH BLOCKED: A local git setting changes how this checkout merges"*"a merge driver (merge.evil.driver)"*"then push again"*) ok ;;
  *) no "#3939 ps_set_apart, a merge driver set: the refusal is on standard error, in words a person can act on (got: $(cat "$TMPROOT/sa.err"))" ;;
esac
case "$(cat "$TMPROOT/sa.err")" in *"refuse "*) no "#3939 ps_set_apart: the answer's first word is not shown to the person" ;; *) ok ;; esac
out="$(set_apart "$T/work" "$HEADC" 2>/dev/null)"; rc=$?
if [ "$rc" -eq 0 ] && [ "$out" = "$HEADC|||REACHED" ]; then ok
else no "#3939 ps_set_apart, a range that merges nothing: the start stays where the gate put it (exit $rc, got: ${out:-nothing})"; fi
NODEF="$TMPROOT/nodef.work"; cp -R "$T/work" "$NODEF"
git -C "$NODEF" symbolic-ref -d refs/remotes/origin/HEAD 2>/dev/null; git -C "$NODEF" update-ref -d refs/remotes/origin/main 2>/dev/null
out="$(set_apart "$NODEF" "$START" 2>/dev/null)"; rc=$?
case "$rc $out" in
  "0 $START||"*"knows no default branch"*"|REACHED") ok ;;
  *) no "#3939 ps_set_apart, no default branch known: the range is judged whole from the start, with the reason (exit $rc, got: ${out:-nothing})" ;;
esac

# No gate asks for the shared answer itself. A file that calls ps_merged_apart and reads the answer
# has a refusal branch of its own to leave out, and one that calls ps_set_apart inside a command
# substitution ends a subshell and carries on. So outside the library and the test suites, nothing
# under payload calls ps_merged_apart, and nothing calls ps_set_apart where its exit is lost.
set_apart_faults() {   # $1 = a payload folder: prints each line at fault, comments and test suites left out
  local f rel
  while IFS= read -r f; do
    rel="${f#"$1"/}"
    case "${rel##*/}" in test-*|test_*) continue ;; esac
    awk -v f="$rel" '
      /^[[:space:]]*#/ { next }
      /ps_merged_apart/ && f != "hooks/lib/push-scope.sh" { print f ": calls ps_merged_apart itself: " $0 }
      /ps_merged_apart[[:space:]]+"/ && f == "hooks/lib/push-scope.sh" && $0 !~ /^  ans="\$\(ps_merged_apart "\$\{1:-\}"\)"$/ { print f ": a second caller of ps_merged_apart in the library: " $0 }
      /(\$\(|`|\|)[[:space:]]*ps_set_apart/ || /ps_set_apart[^|]*\|/ || /ps_set_apart.*&[[:space:]]*$/ { print f ": ps_set_apart where its exit is lost: " $0 }
      /\([[:space:]]*ps_set_apart/ { print f ": ps_set_apart in a subshell: " $0 }
    ' "$f"
  done <<< "$(grep -rIl -e ps_merged_apart -e ps_set_apart "$1" 2>/dev/null)"
}
PAYLOAD="$(cd "$DIR/.." && pwd)"
faults="$(set_apart_faults "$PAYLOAD")"
if [ -z "$faults" ]; then ok
else no "#3939 a file under payload reads the shared answer without the one refusal: $faults"; fi
# Each gate that reads the range is seen to reach it, so the scan above is about something.
for f in hooks/check-deferrals.sh hooks/check-style-guide.sh hooks/check-public-assets.sh hooks/check-duplication.sh \
         hooks/check-grep-quiet-invert.sh hooks/lessons-advisory.sh hooks/lib/push-changes.sh; do
  if [ "$(awk '!/^[[:space:]]*#/ && /^[[:space:]]*ps_set_apart "\$[A-Za-z_]+"$/ { n++ } END { print n + 0 }' "$PAYLOAD/$f" 2>/dev/null)" = 1 ]; then ok
  else no "#3939 $f calls ps_set_apart once, on a line of its own"; fi
done
# The scan is seen to fire (L1), on each fault it names, and to leave a comment and a suite alone.
SA="$TMPROOT/set-apart-scan"; mkdir -p "$SA/hooks/lib"
printf '%s\n' '# ps_merged_apart in a comment is not a call' 'ps_set_apart "$mb"' > "$SA/hooks/good-gate.sh"
printf '%s\n' 'apart="$(ps_merged_apart "$mb")"' > "$SA/hooks/test-some-gate.sh"
printf '%s\n' 'ps_set_apart() {' '  ans="$(ps_merged_apart "${1:-}")"' '}' > "$SA/hooks/lib/push-scope.sh"
if [ -z "$(set_apart_faults "$SA")" ]; then ok
else no "#3939 the scan leaves alone a comment, a test suite, a gate calling ps_set_apart and the library's own one call: $(set_apart_faults "$SA")"; fi
printf '%s\n' 'apart="$(ps_merged_apart "$mb")"' > "$SA/hooks/old-gate.sh"
printf '%s\n' 'x="$(ps_set_apart "$mb")"' > "$SA/hooks/sub-gate.sh"
printf '%s\n' '( ps_set_apart "$mb" )' > "$SA/hooks/paren-gate.sh"
printf '%s\n' 'ps_set_apart "$mb" | cat' > "$SA/hooks/pipe-gate.sh"
printf '%s\n' 'ps_other() {' '  ps_merged_apart "$1"' '}' >> "$SA/hooks/lib/push-scope.sh"
faults="$(set_apart_faults "$SA")"
for f in "hooks/old-gate.sh: calls ps_merged_apart itself" "hooks/sub-gate.sh: ps_set_apart where its exit is lost" \
         "hooks/paren-gate.sh: ps_set_apart in a subshell" "hooks/pipe-gate.sh: ps_set_apart where its exit is lost" \
         "hooks/lib/push-scope.sh: a second caller of ps_merged_apart in the library"; do
  case "$faults" in *"$f"*) ok ;; *) no "#3939 the scan fires on: $f (it found: ${faults:-nothing})" ;; esac
done

# The merge asked alone answers and the checkout's cannot be asked: nothing says the two agree, so
# the answer is the refusal, never as if there were no difference.
refuse_case() {   # $1 = what  $2 = words the refusal must hold  $3 = the repository to copy  $4... = variables for the gate's process
  local what="$1" words="$2" src="$3" w="$TMPROOT/refuse.$RANDOM$RANDOM" ans err left; shift 3
  cp -R "$src" "$w"; mkdir -p "$w.tmp"
  if [ "${SC_LOCAL:-}" = hook ]; then
    mmf_index_hook "$w"
    if mmf_index_hook_answers "$w" "${SC_START:-$START}"; then ok
    else no "#3939 $what fixture: the hook was meant to make an index git writes in the checkout hold HEAD's tree"; fi
    mmf_index_hook_forget "$w"
  fi
  ans="$(cd "$w" && env "HOME=$HOME" "PATH=$PATH_BASE" "TMPDIR=$w.tmp" "$@" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "${SC_START:-$START}" 2>"$w.err")"
  err="$(cat "$w.err" 2>/dev/null)"
  REFUSE_ANS="$ans"
  case $'\n'"$ans" in
    *$'\n'"apart "*|*$'\n'"whole "*) no "#3939 $what: the answer names no tree to judge from and no range judged whole (got: $ans)" ;;
    $'\n'"refuse "*"$words"*) ok ;;
    *) no "#3939 $what: the answer is the refusal, and says so with \"$words\" (got: ${ans:-nothing})" ;;
  esac
  if [ -z "$err" ]; then ok; else no "#3939 $what: the refusal is the answer itself, with nothing on standard error (got: $err)"; fi
  case "$ans" in *"then push again"*"git config --show-origin"*) ok ;; *) no "#3939 $what: the refusal says how to look and what to do (got: ${ans:-nothing})" ;; esac
  if [ -n "${SC_LOCAL:-}" ]; then
    if [ "$(mmf_index_hook_runs "$w")" = 0 ]; then ok
    else no "#3939 $what: no program the checkout holds is run for the answer (ran $(mmf_index_hook_runs "$w") times)"; fi
  fi
  left="$(ls -A "$w.tmp" 2>/dev/null)"
  if [ -z "$left" ] && [ -z "$(find "$w/.git" -name 'ps-merge*' 2>/dev/null)" ]; then ok
  else no "#3939 $what: nothing is left behind in the temporary folder or the git folder (left: ${left:-in the git folder})"; fi
}
HERENO="$TMPROOT/hereno"; mkdir -p "$HERENO"
cat > "$HERENO/git" <<FAKE
#!/bin/bash
case "\${GIT_DIR:-}" in */ps-merge.*) ;; *) for a in "\$@"; do [ "\$a" = merge-tree ] && exit 128; done ;; esac
exec "$REAL_GIT" "\$@"
FAKE
chmod +x "$HERENO/git"
refuse_case "the merge asked in the checkout fails" "could not be compared" "$T/work" "PATH=$HERENO:$PATH_BASE"
case "$REFUSE_ANS" in *"exit 128"*) ok ;; *) no "#3939 the merge asked in the checkout fails: the refusal gives git's exit status (got: ${REFUSE_ANS:-nothing})" ;; esac
case "$REFUSE_ANS" in *"is not the merge"*|*"give differently:"*) no "#3939 the merge asked in the checkout fails: the refusal claims no difference it did not see (got: $REFUSE_ANS)" ;; *) ok ;; esac
SC_LOCAL=hook refuse_case "the merge asked in the checkout fails, and a hook that rewrites every index" "could not be compared" "$T/work" "PATH=$HERENO:$PATH_BASE"
# The checkout names a tree no object holds: the comparison cannot be made, and the answer is the same.
HEREODD="$TMPROOT/hereodd"; mkdir -p "$HEREODD"
cat > "$HEREODD/git" <<FAKE
#!/bin/bash
case "\${GIT_DIR:-}" in */ps-merge.*) ;; *) for a in "\$@"; do [ "\$a" = merge-tree ] && { echo 1234567890123456789012345678901234567890; exit 0; }; done ;; esac
exec "$REAL_GIT" "\$@"
FAKE
chmod +x "$HEREODD/git"
refuse_case "the checkout's merge names a tree no object holds" "could not be compared" "$T/work" "PATH=$HEREODD:$PATH_BASE"
# The two merges differ and no second throwaway folder can be made to list the files in: the
# refusal is the same, without the files.
MKONCE="$TMPROOT/mkonce"; mkdir -p "$MKONCE"
printf '#!/bin/sh\nif [ -e "%s/used" ]; then exit 1; fi\n: > "%s/used"\nexec /usr/bin/mktemp "$@"\n' "$MKONCE" "$MKONCE" > "$MKONCE/mktemp"; chmod +x "$MKONCE/mktemp"
refuse_case "the merges differ and no second throwaway folder can be made" "is not the merge" "$DRV" "PATH=$MKONCE:$PATH_BASE"
if [ -e "$MKONCE/used" ]; then ok
else no "#3939 fixture: the stand in for mktemp was meant to be asked once before it fails"; fi
case "$REFUSE_ANS" in
  *"give differently:"*) no "#3939 the merges differ and no second throwaway folder can be made: no file is named that could not be listed (got: $REFUSE_ANS)" ;;
  *"a merge driver (merge.evil.driver)"*) ok ;;
  *) no "#3939 the merges differ and no second throwaway folder can be made: the refusal still names the merge driver (got: ${REFUSE_ANS:-nothing})" ;;
esac

# Where the checkout's merge cannot be asked, the push is refused even where HEAD holds a file
# both sides changed exactly as main has it. Where git cannot be asked alone the same push is
# refused too, in the words for that state: no tree holding the pushed commit's file is built.
FU="$TMPROOT/full"; mkdir -p "$FU"
(
  g init -q --bare -b main "$FU/origin.git" && g init -q -b main "$FU/work" && cd "$FU/work" || exit 1
  shared "" "" "" > f.js; printf 'FU_ALL_THREE\n' >> f.js; g add . && g commit -qm init
  g remote add origin "$FU/origin.git" && g push -qu origin main && g remote set-head origin main
  g checkout -qb feat; shared "export const s1 = 11;" "" "" > f.js; printf 'FU_ALL_THREE\n' >> f.js; g add . && g commit -qm "feat" && g push -qu origin feat
  g checkout -q main; shared "" "" "export const s8 = 80;" > f.js; printf 'FU_ALL_THREE\n' >> f.js; g add . && g commit -qm "main" && g push -q origin main
  g checkout -q feat; g merge -q --no-commit origin/main; g checkout -q origin/main -- f.js; g commit -q --no-edit
) >"$FU/build.log" 2>&1
FU_START="$(git -C "$FU/work" rev-parse --verify --quiet '@{u}' 2>/dev/null)"
if [ -n "$FU_START" ] && [ "$(blob "$FU/work" HEAD f.js)" = "$(blob "$FU/work" origin/main f.js)" ] \
   && [ "$(git -C "$FU/work" rev-list --merges --count "$FU_START..HEAD" 2>/dev/null)" = 1 ]; then ok
else no "#3939 fixture: the merge commit was meant to hold a file both sides changed exactly as main has it (see $FU/build.log)"; fi
SC_START="$FU_START" refuse_case "the checkout's merge cannot be asked, and HEAD holds the file both sides changed as main has it" "could not be compared" "$FU/work" "PATH=$HERENO:$PATH_BASE"
SC_START="$FU_START" unasked_case "the merge asked alone fails, and HEAD holds the file both sides changed as main has it" "git merge-tree could not work out the merge" "$FU/work" "PATH=$LONEMT:$PATH_BASE"

# ---- more than one commit both sides come from --------------------------------------------------------
# The branch merged a commit of main's and main merged a commit of the branch's, so the pushed
# commit and main's newest have two commits in common and neither is the other's ancestor. None of
# them is taken as the one both come from, and none needs to be: with a git that has no
# merge-tree the push is refused as any other is, and no tree is built from a guess at the base.
CC="$TMPROOT/crisscross"; mkdir -p "$CC"
(
  g init -q --bare -b main "$CC/origin.git" && g init -q -b main "$CC/work" && cd "$CC/work" || exit 1
  printf 'one\n' > a.txt; printf 'CC_UNTOUCHED\n' > untouched.txt; g add . && g commit -qm init
  g remote add origin "$CC/origin.git" && g push -qu origin main && g remote set-head origin main
  g checkout -qb feat; printf 'feat\n' > f.txt; g add . && g commit -qm "feat one"
  g checkout -q main; printf 'main\n' > m.txt; g add . && g commit -qm "main one"
  g checkout -q feat; g merge -q --no-edit main; g push -qu origin feat
  g checkout -q main; g merge -q --no-edit 'feat^1'
  printf 'CC_MAIN_TWO\n' > m2.txt; g add . && g commit -qm "main two" && g push -q origin main
  g checkout -q feat; printf 'CC_OWN\n' > own.txt; g add . && g commit -qm "feat own, not pushed"
  g merge -q --no-edit origin/main
) >"$CC/build.log" 2>&1
CC_START="$(git -C "$CC/work" rev-parse --verify --quiet '@{u}' 2>/dev/null)"
CC_M="$(git -C "$CC/work" merge-base origin/main HEAD 2>/dev/null)"
CC_BASES="$(git -C "$CC/work" merge-base --all "$CC_START" "$CC_M" 2>/dev/null)"
if [ -n "$CC_START" ] && [ -n "$CC_M" ] && [ "$(awk 'END { print NR }' <<< "$CC_BASES")" = 2 ]; then ok
else no "#3939 fixture: the pushed commit and main's were meant to have two commits in common, neither the other's ancestor (see $CC/build.log)"; fi
SC_START="$CC_START" unasked_case "two commits in common, and a git with no merge-tree" "git merge-tree could not work out the merge" "$CC/work" "PATH=$NOMT:$PATH_BASE"
# The control: with git as installed the same history is set apart from the plain merge, so the
# refusal above is the state's doing and not the history's.
ans="$(cd "$CC/work" && env "HOME=$HOME" "PATH=$PATH_BASE" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$CC_START" 2>/dev/null)"
cc_t="${ans#apart }"; cc_t="${cc_t%% *}"
cc_add="$(added "$CC/work" "$cc_t" HEAD)"
case "$ans" in
  "apart "*" $CC_M") ok ;;
  *) no "#3939 two commits in common, git as installed: the answer names the plain merge's tree and main's commit (got: ${ans:-nothing})" ;;
esac
case "$cc_add" in
  *"+CC_MAIN_TWO"*|*"+CC_UNTOUCHED"*) no "#3939 two commits in common, git as installed: main's file and a file nobody changed are set apart (the answer: ${ans:-nothing})" ;;
  *) ok ;;
esac
case "$cc_add" in *"+CC_OWN"*) ok ;; *) no "#3939 two commits in common, git as installed: the branch's own file is judged (the answer: ${ans:-nothing})" ;; esac

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
