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
# The cases load what a gate loads: lib/push-scope.sh, then the file that holds what a refusal
# says after its first line. SCOPE_ONLY is the first alone, for the case where the second is gone.
SCOPE_ONLY="$LIB"
WORDS="$DIR/lib/merge-refusal-words.sh"
LIB="$TMPROOT/gate-libs.sh"
printf '. %q && . %q\n' "$SCOPE_ONLY" "$WORDS" > "$LIB"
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
    b06) printf 'an attributes file (lib/.gitattributes)' ;;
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
# case_of <id> <what it is> <how git's plain answer changes: hides | differs | fails | garbled> <setup>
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
  # It says every place git reads attributes from, and calls none of what it found local: a
  # .gitattributes file can be one every clone holds.
  case "$ans" in
    *"Git reads attributes from a .gitattributes file in the file's folder or any folder above it, from .git/info/attributes, from "*"core.attributesFile"*"attr.tree or GIT_ATTR_SOURCE names."*) ok ;;
    *) no "#3939 $id: with $what, the refusal says every place git reads attributes from (got: ${ans:-nothing})" ;;
  esac
  case "$ans" in *[Ll]ocal*) no "#3939 $id: with $what, the refusal calls nothing local (got: $ans)" ;; *) ok ;; esac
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
# Wherever the attribute comes from, the refusal names that place.
also_names() {   # $1 = a case's id  $2 = words the last case's refusal must hold
  case "$CASE_ANS" in *"$2"*) ok ;; *) no "#3939 $1: the refusal names where the attribute comes from, with \"$2\" (got: ${CASE_ANS:-nothing})" ;; esac
}
case_of a11 "attributes in the file core.attributesFile names" hides s_a11
also_names a11 "an attributes file (core.attributesFile names "
case_of a12 "attributes in XDG_CONFIG_HOME/git/attributes" hides s_a12
also_names a12 "xdg/git/attributes, read for every repository of this user)"
case_of a13 "attributes in ~/.config/git/attributes" hides s_a13
also_names a13 "/.config/git/attributes, read for every repository of this user)"
case_of a15 "attributes in the tree GIT_ATTR_SOURCE names" hides s_a15
also_names a15 "attributes read from a tree (GIT_ATTR_SOURCE names "
case_of a16 "attributes in the tree attr.tree names" hides s_a16
also_names a16 "attributes read from a tree (attr.tree names "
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
s_b06() { printf 'conf.js merge=union\n' > lib/.gitattributes; }
case_of b06 "the union driver named in a .gitattributes in the file's own folder" differs s_b06
# In a linked worktree the files git keeps for the checkout are in the main checkout's git folder,
# and the refusal names them where they are.
WTM="$TMPROOT/wt-main"; cp -R "$T" "$WTM"
git -C "$WTM/work" worktree add -q --detach "$WTM/linked" HEAD >/dev/null 2>&1
git -C "$WTM/work" config merge.evil.driver "$EVIL"
WT_ATTR="$(cd "$WTM/linked" 2>/dev/null && git rev-parse --path-format=absolute --git-path info/attributes 2>/dev/null)"
mkdir -p "${WT_ATTR%/*}" 2>/dev/null; printf 'lib/shared.js merge=evil\n' > "$WT_ATTR"
ans="$(cd "$WTM/linked" && env "HOME=$HOME" "PATH=$PATH_BASE" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$START" 2>/dev/null)"
case "$WT_ATTR" in "$WTM/work/.git/info/attributes"|/private"$WTM/work/.git/info/attributes") ok ;; *) no "#3939 fixture: a linked worktree's attributes file was meant to be in the main checkout's git folder (got: ${WT_ATTR:-nothing})" ;; esac
case "$ans" in
  "refuse PUSH BLOCKED: This checkout does not merge as git merges"*"an attributes file ($WT_ATTR)"*"from $WT_ATTR, from "*) ok ;;
  *) no "#3939 a merge driver named in a linked worktree's attributes file: the refusal names that file where it is, $WT_ATTR (got: ${ans:-nothing})" ;;
esac
case "$ans" in *"(.git/info/attributes)"*|*"from .git/info/attributes"*) no "#3939 in a linked worktree the refusal names no .git/info/attributes, which is not a file there (got: $ans)" ;; *) ok ;; esac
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
# A local merge driver that makes a gate judging from the checkout's merge blame the branch for a
# line it did not write (claude-config#3939). Git asked alone runs no driver, so a gate that asks
# nothing else allows the push such a gate refuses. With two answers the push is refused.
case_of k12 "a merge driver that drops a line both sides hold" differs s_k12
case "$CASE_MAINS" in *"+export const s5 = 5;"*) ok ;; *) no "#3939 k12 fixture: the checkout's merge was meant to lack a line both sides hold, so a gate judging from it reads the line as added" ;; esac
case "$(added "$T/work" "$PLAIN" HEAD)" in *"+export const s5 = 5;"*) no "#3939 k12 fixture: the plain merge was meant to hold that line already" ;; *) ok ;; esac
case "${CASE_ANS//$'\n'/ } " in "refuse "*"give differently: lib/shared.js "*) ok ;; *) no "#3939 k12: a push blamed, from the checkout's merge, for a line a dropping merge driver took out is refused, with the driver's file named (got: ${CASE_ANS:-nothing})" ;; esac
case_of k13 "a merge driver that fails" differs s_k13
case "$CASE_MAINS" in *"+export const s8 = 80;"*) ok ;; *) no "#3939 k13 fixture: the checkout's merge was meant to keep the pushed file, so a gate judging from it reads main's own line as added" ;; esac
case "$(added "$T/work" "$PLAIN" HEAD)" in *"+export const s8 = 80;"*) no "#3939 k13 fixture: the plain merge was meant to hold main's line already" ;; *) ok ;; esac
case "${CASE_ANS//$'\n'/ } " in "refuse "*"give differently: lib/shared.js "*) ok ;; *) no "#3939 k13: a push blamed, from the checkout's merge, for a line of main's own under a failing merge driver is refused, with the driver's file named (got: ${CASE_ANS:-nothing})" ;; esac
# A driver that prints on standard output puts its words where git prints the tree, so the
# checkout's merge names no tree and there is nothing to compare with.
case_of k14 "a merge driver that prints on standard output" garbled s_k14

# ---- the refusal says exactly how to unset a merge driver for one push (claude-config#3908) ----------
# Each case registers a driver as an installer does and names it in a .gitattributes, then reads
# the refusal. The two commands are cut from the refusal's own lines, never written here, and run
# from another folder: after the first the push is judged from the plain merge, and after the
# second the settings file is byte for byte what it was and the push is refused in the same words.
GEN_NAME="the generated file driver"
cmds_of() { printf '%s\n' "$1" | sed -n 's/^  \(git config --file .*\)$/\1/p'; }   # $1 = a refusal
ask() {   # $1 = a work tree  $2... = variables for the gate's process : the shared answer there
  local w="$1"; shift
  ( cd "$w" && env "$@" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$START" 2>/dev/null )
}
fresh() {   # $1 = id  $2 = setup : a copy with the setup run in it; sets U_ROOT, U_W, U_FILE, U_VARS
  local line
  U_ROOT="$TMPROOT/unset.$1"; U_W="$U_ROOT/work"; U_VARS=()
  mkdir -p "$U_ROOT/home"
  cp -R "$T/work" "$U_W" && cp -R "$T/origin.git" "$U_ROOT/origin.git"
  git -C "$U_W" remote set-url origin "$U_ROOT/origin.git"
  # A setup prints the settings file it wrote, and writes ../askin where the gate runs elsewhere.
  U_FILE="$(cd "$U_W" && HOME="$U_ROOT/home" "$2" 2>"$U_ROOT/setup.log")"
  U_VARS=("HOME=$U_ROOT/home" "PATH=$PATH_BASE")
  if [ -f "$U_ROOT/env" ]; then while IFS= read -r line; do U_VARS+=("$line"); done < "$U_ROOT/env"; fi
  if [ -f "$U_ROOT/askin" ]; then U_W="$(cat "$U_ROOT/askin")"; fi
}
unset_case() {   # $1 = id  $2 = what is set and where  $3 = setup  $4 = what the refusal calls it, with its name
  local id="$1" what="$2" setup="$3" called="$4" ans cmds out back sum quoted sq="'" esc="'\\''"
  fresh "$id" "$setup"
  sum="$(shasum "$U_FILE" 2>/dev/null)"
  ans="$(ask "$U_W" "${U_VARS[@]}")"
  cmds="$(cmds_of "$ans")"
  out="$(sed -n 1p <<< "$cmds")"; back="$(sed -n 2p <<< "$cmds")"
  case "$ans" in
    "refuse PUSH BLOCKED: This checkout does not merge as git merges"*) ok ;;
    *) no "#3908 $id fixture: with $what, the push was meant to be refused for a merge that differs (got: ${ans:-nothing})" ;;
  esac
  if [ -n "$sum" ] && [ -n "$out" ] && [ -n "$back" ] && [ "$(grep -c . <<< "$cmds")" = 2 ]; then ok
  else no "#3908 $id: with $what, the refusal gives two commands, one that unsets it and one that puts it back (got: ${ans:-nothing})"; return 0; fi
  case "$ans" in
    *$'\n'"To unset the $called for one push, run this."*$'\n'"  $out"$'\n'"Then push again. Afterwards put it back, exactly as it was, with:"$'\n'"  $back"$'\n'"What to do: "*) ok ;;
    *) no "#3908 $id: with $what, the refusal says the first command, then to push again, then the second (got: $ans)" ;;
  esac
  quoted="$sq${U_FILE//$sq/$esc}$sq"
  case "$out$back" in *"--file $quoted "*"--file $quoted "*) ok ;; *) no "#3908 $id: with $what, both commands name the file it is set in, in single quotes: $quoted (got: $out and $back)" ;; esac
  ( cd "$U_ROOT" && env "${U_VARS[@]}" bash -c "$out" ) >"$U_ROOT/out.log" 2>&1
  if [ "$(ask "$U_W" "${U_VARS[@]}")" = "apart $PLAIN $M" ]; then ok
  else no "#3908 $id: with $what, after the refusal's first command the push is judged from the plain merge, with nothing else said (ran: $out; $(cat "$U_ROOT/out.log"))"; fi
  ( cd "$U_ROOT" && env "${U_VARS[@]}" bash -c "$back" ) >"$U_ROOT/back.log" 2>&1
  if [ "$(shasum "$U_FILE" 2>/dev/null)" = "$sum" ]; then ok
  else no "#3908 $id: with $what, after the refusal's second command the settings file is byte for byte what it was (ran: $back; $(cat "$U_ROOT/back.log"))"; fi
  if [ "$(ask "$U_W" "${U_VARS[@]}")" = "$ans" ]; then ok
  else no "#3908 $id: with $what, once it is put back the push is refused in the same words"; fi
}
gen_attr() { printf 'lib/shared.js merge=gen\n' > .gitattributes; }
gen_keys() {   # $1... = git config's own arguments for where: the three keys an installer writes, with a section after them
  git config "$@" merge.gen.name "$GEN_NAME"; git config "$@" merge.gen.driver "${GEN_DRIVER:-$EVIL}"
  git config "$@" merge.gen.recursive binary; git config "$@" after.it kept
}
s_u01() { gen_keys; gen_attr; printf '%s\n' "$PWD/.git/config"; }
s_u02() {
  git config extensions.worktreeConfig true
  git worktree add -q --detach ../linked HEAD >/dev/null 2>&1
  ( cd ../linked && gen_keys --worktree && gen_attr && pwd -P > ../askin && git rev-parse --path-format=absolute --git-path config.worktree )
}
s_u03() { gen_keys --file "$HOME/.gitconfig"; gen_attr; printf '%s\n' "$HOME/.gitconfig"; }
# The included file's name holds a single quote and spaces, which the commands have to carry.
s_u04() { local inc="${PWD%/*}/it's an inc.cfg"; gen_keys --file "$inc"; git config include.path "$inc"; gen_attr; printf '%s\n' "$inc"; }
# A value holding a single quote, a double quote, spaces, a backslash and a percent sign.
ODD='sh -c "git show HEAD:lib/shared.js > \"\$1\" # it'"'"'s a\\b" x %A'
s_u05() { GEN_DRIVER="$ODD" gen_keys; gen_attr; printf '%s\n' "$PWD/.git/config"; }
s_u06() { git config merge.renormalize true; git config filter.gen.clean 'git show HEAD:lib/shared.js'; git config filter.gen.smudge cat; git config after.it kept; printf 'lib/shared.js filter=gen\n' > .git/info/attributes; printf '%s\n' "$PWD/.git/config"; }
# A settings file other repositories read too takes the driver away from every one of them until
# it is put back, and the refusal says so before the first command. A file this repository alone
# reads gets no such sentence.
WIDE_WORDS="is off in every repository that reads that file, not only this one:"
wide_said() {   # $1 = id  $2 = where the file is  $3 = yes | no : whether the refusal says other repositories lose it too
  case "$3:$(ask "$U_W" "${U_VARS[@]}")" in
    yes:*"Until the second command is run, the merge driver gen $WIDE_WORDS"$'\n'"  git config --file "*) ok ;;
    yes:*) no "#3908 $1: with the driver in $2, the refusal says before the first command that every repository that reads the file loses it until the second is run" ;;
    no:*"$WIDE_WORDS"*) no "#3908 $1: with the driver in $2, which this repository alone reads, the refusal does not say other repositories lose it" ;;
    no:*) ok ;;
  esac
}
unset_case u01 "a merge driver in the repository's settings" s_u01 "merge driver gen"
wide_said u01 "the repository's settings" no
unset_case u02 "a merge driver in a linked worktree's own settings" s_u02 "merge driver gen"
case "$U_FILE" in */worktrees/*/config.worktree) ok ;; *) no "#3908 u02 fixture: the driver was meant to be in the linked worktree's own settings file (got: ${U_FILE:-nothing})" ;; esac
wide_said u02 "a linked worktree's own settings" no
unset_case u03 "a merge driver in ~/.gitconfig" s_u03 "merge driver gen"
wide_said u03 "~/.gitconfig" yes
unset_case u04 "a merge driver in a file include.path names" s_u04 "merge driver gen"
wide_said u04 "an included file outside the repository" yes
# An included file inside the git folder is this repository's own.
s_u10() { gen_keys --file .git/extra.inc; git config include.path extra.inc; gen_attr; printf '%s\n' "$PWD/.git/extra.inc"; }
unset_case u10 "a merge driver in a file inside the git folder that include.path names" s_u10 "merge driver gen"
wide_said u10 "an included file inside the git folder" no
unset_case u05 "a merge driver whose command holds quotes, spaces, a backslash and a percent sign" s_u05 "merge driver gen"
if [ "$(git -C "$U_W" config --get merge.gen.driver 2>/dev/null)" = "$ODD" ]; then ok
else no "#3908 u05: the driver's command is the same text after it was unset and put back"; fi
case "$(ask "$U_W" "${U_VARS[@]}")" in *"$ODD"*|*"$GEN_NAME"*) no "#3908 u05: the refusal shows no value of the driver's keys, which can hold a credential" ;; *) ok ;; esac
unset_case u06 "a clean filter in the repository's settings" s_u06 "filter gen"
# A driver no attribute names changes no merge: the push is judged as with nothing set, and the
# answer says nothing about unsetting it.
s_u07() { gen_keys; printf '%s\n' "$PWD/.git/config"; }
fresh u07 s_u07
if [ "$(ask "$U_W" "${U_VARS[@]}")" = "apart $PLAIN $M" ]; then ok
else no "#3908 u07: with a merge driver registered that no attribute names, the push is judged from the plain merge and nothing else is said (got: $(ask "$U_W" "${U_VARS[@]}"))"; fi

# Where no command would work as printed the refusal gives none, says why, and names the keys.
none_case() {   # $1 = id  $2 = what  $3 = setup  $4 = words the reason must hold  $5 = the driver's name, gen where none is given
  local id="$1" what="$2" ans name="${5:-gen}"
  fresh "$id" "$3"
  ans="$(ask "$U_W" "${U_VARS[@]}")"
  case "$ans" in
    "refuse PUSH BLOCKED: This checkout does not merge as git merges"*) ok ;;
    *) no "#3908 $id fixture: with $what, the push was meant to be refused for a merge that differs (got: ${ans:-nothing})" ;;
  esac
  if [ -z "$(cmds_of "$ans")" ]; then ok; else no "#3908 $id: with $what, the refusal prints no command (got: $(cmds_of "$ans"))"; fi
  case "$ans" in
    *$'\n'"No exact command can be given to unset the merge driver $name for one push: "*"merge.$name.*"*"$4"*$'\n'"What to do: "*) ok ;;
    *) no "#3908 $id: with $what, the refusal says why there is no command, with \"$4\", and names the keys (got: ${ans:-nothing})" ;;
  esac
  case "$ans" in *"$EVIL"*|*"$GEN_NAME"*) no "#3908 $id: with $what, the refusal shows no value of the driver's keys, which can hold a credential (got: $ans)" ;; *) ok ;; esac
}
s_n01() { gen_attr; envfile "GIT_CONFIG_COUNT=1" "GIT_CONFIG_KEY_0=merge.gen.driver" "GIT_CONFIG_VALUE_0=$EVIL"; }
s_n02() { gen_attr; envfile "GIT_CONFIG_PARAMETERS='merge.gen.driver'='$EVIL'"; }
s_n03() { git config merge.gen.driver "$EVIL"; git config --file "$HOME/.gitconfig" merge.gen.name "$GEN_NAME"; gen_attr; }
s_n04() { gen_keys; gen_attr; chmod a-w .git/config .git; }
s_n05() { gen_keys; git config merge-off-for-one-push.gen.driver "$EVIL"; gen_attr; }
none_case n01 "a merge driver in the GIT_CONFIG_COUNT variables" s_n01 "GIT_CONFIG_COUNT"
none_case n02 "a merge driver in GIT_CONFIG_PARAMETERS" s_n02 "GIT_CONFIG_PARAMETERS"
none_case n03 "a merge driver whose keys are in two files" s_n03 "are set in 2 places"
if [ "$(id -u)" != 0 ]; then
  none_case n04 "a merge driver in a settings file that cannot be written" s_n04 "cannot be written from here"
  chmod u+w "$U_ROOT/work/.git" "$U_ROOT/work/.git/config" 2>/dev/null
  # Git would replace a read only file in a folder it can write, so the reason says what the file
  # is, not that it cannot be written.
  s_n09() { gen_keys; gen_attr; chmod a-w .git/config; }
  none_case n09 "a merge driver in a read only settings file in a folder that can be written" s_n09 "that file is read only"
  case "$(ask "$U_W" "${U_VARS[@]}")" in *"cannot be written"*) no "#3908 n09: a read only settings file in a folder that can be written is not said to be one that cannot be written" ;; *) ok ;; esac
  chmod u+w "$U_ROOT/work/.git/config" 2>/dev/null
  # Git makes its lock file in the folder, so a file that can be written is no use in a folder
  # that cannot.
  s_n10() { gen_keys; gen_attr; chmod a-w .git; }
  none_case n10 "a merge driver in a settings file that can be written, in a folder that cannot" s_n10 "cannot be written from here"
  if [ -w "$U_ROOT/work/.git/config" ] && [ ! -w "$U_ROOT/work/.git" ]; then ok
  else no "#3908 n10 fixture: the settings file was meant to be one that can be written, in a folder that cannot"; fi
  chmod u+w "$U_ROOT/work/.git" 2>/dev/null
else
  echo "SUITE-PART-UNMEASURED #3908 n04, n09 and n10 (no command for a settings file, or its folder, that cannot be written), because this run is root's, which can write both"
fi
none_case n05 "a merge driver beside one set aside before and never put back" s_n05 "already holds a section merge-off-for-one-push.gen"
# Which of the two sections to keep is the person's to judge, so the refusal says what to compare
# and where, and gives no command that deletes one.
n05_ans="$(ask "$U_W" "${U_VARS[@]}")"
case "$n05_ans" in
  *"Compare the keys of the two sections in that file, merge.gen and merge-off-for-one-push.gen: git reads only merge.gen. Edit the file so that the keys you use are under merge.gen and the section merge-off-for-one-push.gen is gone, then push again to read the commands."$'\n'*) ok ;;
  *) no "#3908 n05: beside a driver set aside before, the refusal says which two sections to compare, in which file, and which one git reads (got: ${n05_ans:-nothing})" ;;
esac
case "$n05_ans" in
  *"Delete whichever"*|*"--remove-section"*|*"--unset"*) no "#3908 n05: beside a driver set aside before, the refusal gives no command that deletes a section or a key (got: $n05_ans)" ;;
  *) ok ;;
esac
# The settings are read apart at one control character, so a setting that holds it could put a key
# under the wrong file.
s_n06() { gen_keys; git config merge.gen.recursive "a"$'\034'"b"; gen_attr; }
none_case n06 "a merge driver beside a value that holds the character the settings are read apart at" s_n06 "could not be read apart for certain"
# A path that does not paste on one line gets that reason, and is shown with a question mark where
# the character is, so the refusal's own line stays one line. A file git reads twice gets its own.
s_p01() { local inc="${PWD%/*}/a"$'\t'"b.cfg"; gen_keys --file "$inc"; git config include.path "$inc"; gen_attr; }
s_p02() { local inc="${PWD%/*}/a"$'\n'"b.cfg"; gen_keys --file "$inc"; git config include.path "$inc"; gen_attr; }
s_p03() { local inc="${PWD%/*}/twice.cfg"; gen_keys --file "$inc"; git config include.path "$inc"; git config --file "$HOME/.gitconfig" include.path "$inc"; gen_attr; }
none_case p01 "a merge driver in an included file whose path holds a tab" s_p01 "a?b.cfg, a path that holds a character that does not paste on one line"
case "$(ask "$U_W" "${U_VARS[@]}")" in *$'\t'*) no "#3908 p01: the refusal shows a tab in a path as a question mark, never as the tab" ;; *) ok ;; esac
none_case p02 "a merge driver in an included file whose path holds a line end" s_p02 "a?b.cfg, a path that holds a character that does not paste on one line"
none_case p03 "a merge driver in a file included from two places" s_p03 "as happens when a file is included more than once"
# Git's rename reads a section's name only as far as the first closing bracket, so it never finds
# a name that holds one.
s_n07() { git config 'merge.a]b.name' "$GEN_NAME"; git config 'merge.a]b.driver' "$EVIL"; git config after.it kept; printf 'lib/shared.js merge=a]b\n' > .gitattributes; }
none_case n07 "a merge driver whose name holds a closing square bracket" s_n07 "only as far as the first ]" 'a]b'
# A name that holds a tab would not paste on one line. No attribute can name it, because a tab
# ends an attribute's value, so it is made the driver for every file through merge.default.
TAB_NAME="a"$'\t'"b"
s_n11() { git config "merge.$TAB_NAME.name" "$GEN_NAME"; git config "merge.$TAB_NAME.driver" "$EVIL"; git config merge.default "$TAB_NAME"; git config after.it kept; }
fresh n11 s_n11
ans="$(ask "$U_W" "${U_VARS[@]}")"
case "$ans" in
  "refuse PUSH BLOCKED: This checkout does not merge as git merges"*) ok ;;
  *) no "#3908 n11 fixture: with a merge driver whose name holds a tab made the default, the push was meant to be refused for a merge that differs (got: ${ans:-nothing})" ;;
esac
if [ -z "$(cmds_of "$ans")" ]; then ok; else no "#3908 n11: with a merge driver whose name holds a tab, the refusal prints no command (got: $(cmds_of "$ans"))"; fi
case "$ans" in
  *$'\n'"No exact command can be given to unset a merge driver for one push: its name holds a character that does not paste on one line."$'\n'*) ok ;;
  *) no "#3908 n11: with a merge driver whose name holds a tab, the refusal says the name does not paste on one line (got: ${ans:-nothing})" ;;
esac
# Git writes a settings file that is a link where the link leads, with its lock file beside the
# file itself, so it is that file's folder that has to take a new file, not the link's.
s_link() { mkdir -p ../dotfiles; gen_keys --file ../dotfiles/gitconfig; ln -s "${PWD%/*}/dotfiles/gitconfig" "$HOME/.gitconfig"; gen_attr; printf '%s\n' "$HOME/.gitconfig"; }
s_n08() { s_link >/dev/null; chmod a-w ../dotfiles; }
s_u09() { s_link; chmod a-w "$HOME"; }
if [ "$(id -u)" != 0 ]; then
  none_case n08 "a merge driver in a settings file that is a link to a file in a folder that cannot be written" s_n08 "cannot be written from here"
  chmod u+w "$U_ROOT/dotfiles" 2>/dev/null
  unset_case u09 "a merge driver in a settings file that is a link, in a folder that cannot be written, to a file in a folder that can" s_u09 "merge driver gen"
  chmod u+w "$U_ROOT/home" 2>/dev/null
else
  echo "SUITE-PART-UNMEASURED #3908 n08 and u09 (a settings file that is a link, with the link's folder or the file's folder one that cannot be written), because this run is root's, which can write both"
fi

# A command is printed only where the section is opened by the line git itself writes, alone on
# its line: git's rename does not find a header written with a capital, and it writes any other
# spelling again in git's own, so the file would not come back as it was.
s_hdr() { printf '%b' "$HDR" >> .git/config; git config after.it kept; gen_attr; printf '%s\n' "$PWD/.git/config"; }
HDR_WORDS="is not written exactly as git writes it"
HDR='[Merge "gen"]\n\tdriver = '"$EVIL"'\n' none_case h01 "a merge driver whose section header is written with a capital" s_hdr "$HDR_WORDS"
HDR='    [merge "gen"]\n\tdriver = '"$EVIL"'\n' none_case h02 "a merge driver whose section header is indented" s_hdr "$HDR_WORDS"
HDR='[merge "gen"] driver = '"$EVIL"'\n' none_case h03 "a merge driver whose key is on its section header's line" s_hdr "$HDR_WORDS"
HDR='[merge "gen"] # the generated file driver\n\tdriver = '"$EVIL"'\n' none_case h04 "a merge driver whose section header has a comment after it" s_hdr "$HDR_WORDS"
HDR='[merge "gen"]\r\n\tdriver = '"$EVIL"'\r\n' none_case h05 "a merge driver in a settings file whose lines end in a carriage return" s_hdr "$HDR_WORDS"
HDR='[merge.gen]\n\tdriver = '"$EVIL"'\n' none_case h06 "a merge driver whose section header is written with a dot" s_hdr "$HDR_WORDS"
HDR='[merge   "gen"]\n\tdriver = '"$EVIL"'\n' none_case h07 "a merge driver whose section header has three spaces before the name" s_hdr "$HDR_WORDS"
HDR='[merge "gen"]  \n\tdriver = '"$EVIL"'\n' none_case h08 "a merge driver whose section header has spaces after it" s_hdr "$HDR_WORDS"
# Only what git's rename would write again: a second header with no key under it, which git lists
# nothing for.
HDR='[merge "gen"]\n\tdriver = '"$EVIL"'\n[merge   "gen"]\n' none_case h09 "a merge driver whose section is opened a second time, with no key, by a header git did not write" s_hdr "$HDR_WORDS"
# Only what git reads and its rename does not: a header after another on one line.
HDR='[merge "gen"]\n\tname = x\n[between] [merge "gen"]\n\tdriver = '"$EVIL"'\n' none_case h10 "a merge driver whose key is under a header that follows another on one line" s_hdr "$HDR_WORDS"
# The same for the name a section set aside is given: its header would be written again too.
HDR='[merge "gen"]\n\tdriver = '"$EVIL"'\n[merge-off-for-one-push   "gen"]\n' none_case h11 "a merge driver beside an empty section set aside before, under a header git did not write" s_hdr "already holds a section merge-off-for-one-push.gen"
# Headers as git writes them still get the commands, whatever is under them: the section twice,
# keys indented with spaces and a comment after a value.
HDR='[merge "gen"]\n    driver = '"$EVIL"' ; a comment\n[between]\n\tit = kept\n[merge "gen"]\n    name = x\n' unset_case u08 "a merge driver whose section is written twice by hand, each header as git writes one" s_hdr "merge driver gen"

# Git's rename compares a header with the name it looks for only as far as the line's first
# closing bracket, so it takes the header of a second driver whose name is the first's and a
# bracket, and a value's continued line that begins like one, for the first driver's own, and
# writes the rest of that line on a line of its own, which git cannot read.
s_hdr_inc() { local inc="${PWD%/*}/inc.cfg"; printf '%b' "$HDR" > "$inc"; git config include.path "$inc"; git config after.it kept; gen_attr; printf '%s\n' "$inc"; }
broken_by_rename() {   # $1 = id  $2 = what : the fixture is one the rename breaks: run all the same, it leaves a file git cannot read
  ( cd "$U_ROOT" && env "${U_VARS[@]}" git config --file "$U_FILE" --rename-section merge.gen merge-off-for-one-push.gen ) >/dev/null 2>&1
  if ( cd "$U_W" && env "${U_VARS[@]}" git config --list ) >/dev/null 2>&1; then no "#3939 $1 fixture: with $2, renaming the section was meant to leave a file git cannot read"; else ok; fi
}
HDR='[merge "gen"]\n\tdriver = '"$EVIL"'\n[merge "gen]x"]\n\tdriver = '"$EVIL"'\n' none_case h12 "a second merge driver in the file whose name is the first's, a closing bracket and more" s_hdr "$HDR_WORDS"
broken_by_rename h12 "a second merge driver named gen]x"
HDR='[merge "gen"]\n\tdriver = '"$EVIL"'\n[merge "gen]"]\n\tdriver = '"$EVIL"'\n' none_case h13 "a second merge driver in the file whose name is the first's and a closing bracket" s_hdr "$HDR_WORDS"
HDR='[between]\n\tit = a \\\n[merge "gen]"\n[merge "gen"]\n\tdriver = '"$EVIL"'\n' none_case h14 "a value continued onto a line that begins as the header does, as far as a closing bracket" s_hdr "$HDR_WORDS"
broken_by_rename h14 "a value continued onto a line that begins [merge \"gen]"
HDR='[merge "gen"]\n\tdriver = '"$EVIL"'\n[merge "gen]x"]\n\tdriver = '"$EVIL"'\n' none_case h15 "the same second merge driver, in a file include.path names" s_hdr_inc "$HDR_WORDS"
HDR='[merge "gen"]\n\tdriver = '"$EVIL"'\n[merge-off-for-one-push "gen]x"]\n\tdriver = '"$EVIL"'\n' none_case h16 "a section whose name is the set aside name's, a closing bracket and more" s_hdr "$HDR_WORDS"
# A second driver whose name goes on with a double quote is written with a backslash before it,
# which git's rename does not take for the first driver's header: the commands are given and work.
HDR='[merge "gen"]\n\tdriver = '"$EVIL"'\n[merge "gen\\"x"]\n\tdriver = '"$EVIL"'\n' unset_case u11 "a second merge driver in the file whose name is the first's, a double quote and more" s_hdr "merge driver gen"
if [ "$(git -C "$U_W" config --get 'merge.gen"x.driver' 2>/dev/null)" = "$EVIL" ]; then ok
else no "#3939 u11 fixture: the second driver was meant to be named gen\"x"; fi

# Git's rename cuts a line short at a null byte and joins the next line to it, and a line read in
# the shell has lost the byte, so neither reading of a header sees one. A settings file that holds
# a null byte gets no command, wherever in the file the byte is. The driver here is the program
# true, which keeps the branch's side of the file.
NUL_WORDS="that file holds a null byte"
nul_count() { LC_ALL=C tr -d -c '\000' < "$1" 2>/dev/null | wc -c | tr -d ' '; }   # $1 = a file
not_put_back() {   # $1 = id  $2 = what : the fixture is one git's two renames do not put back: run all the same, the file is not what it was
  local sum
  sum="$(shasum "$U_FILE" 2>/dev/null)"
  ( cd "$U_ROOT" || exit 1
    env "${U_VARS[@]}" git config --file "$U_FILE" --rename-section merge.gen merge-off-for-one-push.gen
    env "${U_VARS[@]}" git config --file "$U_FILE" --rename-section merge-off-for-one-push.gen merge.gen ) >/dev/null 2>&1
  if [ -n "$sum" ] && [ "$(shasum "$U_FILE" 2>/dev/null)" != "$sum" ]; then ok
  else no "#3939 $1 fixture: with $2, git's two renames were meant to leave the settings file other than it was"; fi
}
nul_case() {   # $1 = id  $2 = where the null byte is : HDR holds the lines the settings file is given
  none_case "$1" "a null byte in a comment $2" s_hdr "$NUL_WORDS"
  if [ "$(nul_count "$U_FILE")" = 1 ]; then ok
  else no "#3939 $1 fixture: the settings file was meant to hold one null byte (it holds $(nul_count "$U_FILE"))"; fi
  case "$(ask "$U_W" "${U_VARS[@]}")" in
    *"$HDR_WORDS"*) no "#3939 $1: with a null byte in a comment $2, the refusal does not say a header is written another way than git writes it" ;;
    *) ok ;;
  esac
  not_put_back "$1" "a null byte in a comment $2"
}
HDR='# a note\000 and more\n[merge "gen"]\n\tdriver = true\n' nul_case z01 "on the line before the driver's section"
HDR='[merge "gen"]\n\t# a note\000 and more\n\tdriver = true\n' nul_case z02 "inside the driver's section"
HDR='[merge "gen"]\n\tdriver = true\n# a note\000 and more\n' nul_case z03 "after the driver's section"
# Git's rename writes a header again with a line end after it, so a header that is the file's last
# line and has none comes back one byte longer. Nothing is written after the lines here, so the
# file ends on them.
s_hdr_end() { printf '%b' "$HDR" >> .git/config; gen_attr; printf '%s\n' "$PWD/.git/config"; }
HDR='[merge "gen"]\n\tdriver = true\n[merge "gen"]' none_case e01 "a merge driver whose section is opened again by the file's last line, which has no line end" s_hdr_end "$HDR_WORDS"
if [ "$(tail -c 13 "$U_FILE" 2>/dev/null)" = '[merge "gen"]' ]; then ok
else no "#3939 e01 fixture: the settings file was meant to end on the header, with no line end after it"; fi
not_put_back e01 "a header that is the file's last line and has no line end"

# The words file's reading of one line is git's own: each line is put to git's rename alone in a
# file, and git renaming it is the answer the reading must give.
rr_git() {   # $1 = a line  $2 = the name : whether git's rename takes the line for the header of merge.<name>
  printf '%s\n\tk = v\n' "$1" > "$TMPROOT/rr.cfg"
  env "HOME=$TMPROOT/home" "PATH=$PATH_BASE" git config --file "$TMPROOT/rr.cfg" --rename-section "merge.$2" "zz.$2" >/dev/null 2>&1
}
rr_words() { ( . "$WORDS" && ps__rename_reads "$1" merge "$2" ) 2>/dev/null; }   # $1 = a line  $2 = the name
rr_took=0
while IFS= read -r rr_line; do
  [ -n "$rr_line" ] || continue
  for rr_name in gen genx; do
    rr_git "$rr_line" "$rr_name"; rr_a=$?
    rr_words "$rr_line" "$rr_name"; rr_b=$?
    [ "$rr_a" = 0 ] && rr_took=$((rr_took+1))
    if { [ "$rr_a" = 0 ] && [ "$rr_b" = 0 ]; } || { [ "$rr_a" != 0 ] && [ "$rr_b" != 0 ]; }; then ok
    else no "#3939 the words file reads the line $rr_line as git's rename does for merge.$rr_name (git's rename exit $rr_a, the words file's reading $rr_b)"; fi
  done
done <<'LINES'
[merge "gen"]
[merge "gen]x"]
[merge "gen]"]
[merge "gen]
[merge "gen\"x"]
[merge "genx"]
[merge "ge\n"]
[merge "gen" ]
[merge   "gen"] k = v
[merge "ge"]
[merge.gen]
[merge.gen]x"]
[merge.genx]
[merge. gen]
[merge "gen
[Merge "gen"]
[merge-off-for-one-push "gen"]
[merge]
LINES
if [ "$rr_took" -ge 8 ]; then ok
else no "#3939 fixture: git's rename was meant to take several of the lines put to it (it took $rr_took)"; fi
# A closing bracket after a backslash ends git's comparison one character further into the name
# it looks for, so the line is taken for a name one character longer than the text it holds. For
# the text's own name git then reads past the name's end, and the line is counted as taken.
if rr_git '[merge "gen\]"]' genx && rr_words '[merge "gen\]"]' genx; then ok
else no "#3939 the words file takes [merge \"gen\\]\"] for the header of merge.genx, as git's rename does"; fi
if rr_words '[merge "gen\]"]' gen; then ok
else no "#3939 the words file counts [merge \"gen\\]\"] as a line git's rename would take for merge.gen, where git reads past the end of the name"; fi

# ---- commands only for the driver or filter the differing files use (claude-config#3908) -------------
# Setting aside a filter in the user's settings turns it off for every repository, so one that no
# attribute of the differing files names gets no command. Where git check-attr cannot say which
# is used, or names none of those set here, every one found is covered and the refusal says so.
ONLY_WORDS="Only the merge drivers and filters those files use"
lfs_keys() { git config --file "$HOME/.gitconfig" filter.lfs.clean 'git-lfs clean -- %f'; git config --file "$HOME/.gitconfig" filter.lfs.smudge 'git-lfs smudge -- %f'; git config --file "$HOME/.gitconfig" filter.lfs.process 'git-lfs filter-process'; }
s_d01() { lfs_keys; gen_keys; gen_attr; printf '%s\n' "$PWD/.git/config"; }
unset_case d01 "a merge driver the file uses, and the filter lfs in ~/.gitconfig that no file uses" s_d01 "merge driver gen"
d_ans="$(ask "$U_W" "${U_VARS[@]}")"
case "$d_ans" in
  *"a filter (filter.lfs.clean)"*$'\n'"$ONLY_WORDS"*$'\n'"To unset the merge driver gen for one push"*) ok ;;
  *) no "#3908 d01: the refusal still names the filter lfs as found, and says commands are given only for what the files use (got: ${d_ans:-nothing})" ;;
esac
case "$d_ans" in *"the filter lfs"*) no "#3908 d01: no line says how to unset the filter lfs, which no differing file uses (got: $d_ans)" ;; *) ok ;; esac
s_d02() { gen_keys; git config merge.other.driver "$EVIL"; gen_attr; printf '%s\n' "$PWD/.git/config"; }
unset_case d02 "two merge drivers, one of them named by the file's attribute" s_d02 "merge driver gen"
case "$(ask "$U_W" "${U_VARS[@]}")" in *"the merge driver other"*) no "#3908 d02: no line says how to unset the merge driver other, which no differing file uses" ;; *) ok ;; esac
# The listed files are paths from the top of the working tree, so git is asked there wherever
# the push is typed.
s_d03() { s_d02; printf '%s\n' "$PWD/lib" > ../askin; }
unset_case d03 "those two merge drivers, with the push typed in a folder below the top" s_d03 "merge driver gen"
# A git whose check-attr fails: nothing says which is used, so every one found is covered.
NOCA="$TMPROOT/noca"; mkdir -p "$NOCA"
cat > "$NOCA/git" <<FAKE
#!/bin/bash
for a in "\$@"; do [ "\$a" = check-attr ] && { echo "fatal: check-attr is made to fail here" >&2; exit 128; }; done
exec "$REAL_GIT" "\$@"
FAKE
chmod +x "$NOCA/git"
all_case() {   # $1 = id  $2 = what  $3 = setup  $4 = how many commands  $5 = a pattern the refusal must match
  local id="$1" what="$2" ans
  fresh "$id" "$3"
  ans="$(ask "$U_W" "${U_VARS[@]}")"
  case "$ans" in
    "refuse PUSH BLOCKED: This checkout does not merge as git merges"*) ok ;;
    *) no "#3908 $id fixture: with $what, the push was meant to be refused for a merge that differs (got: ${ans:-nothing})" ;;
  esac
  if [ "$(cmds_of "$ans" | grep -c .)" = "$4" ]; then ok
  else no "#3908 $id: with $what, the refusal gives $4 commands (got: ${ans:-nothing})"; fi
  case "$ans" in
    $5) ok ;;
    *) no "#3908 $id: with $what, the refusal says which are covered and why (got: ${ans:-nothing})" ;;
  esac
}
NOT_TOLD="Which merge driver or filter is used for the files the two merges give differently could not be told from here"
s_d04() { s_d01 >/dev/null; git config merge.other.driver "$EVIL"; envfile "PATH=$NOCA:$PATH_BASE"; }
all_case d04 "two merge drivers, the filter lfs, and a git whose check-attr fails" s_d04 6 \
  "*"$'\n'"$NOT_TOLD*each one found is covered below."$'\n'"To unset the merge driver gen for one push*To unset the merge driver other for one push*To unset the filter lfs for one push*"
# In a partial clone git check-attr fetches an attributes file the clone lacks, so it is not asked.
s_d05() { s_d02 >/dev/null; git config remote.origin.promisor true; }
all_case d05 "two merge drivers in a clone marked as a partial clone" s_d05 4 \
  "*"$'\n'"$NOT_TOLD*"$'\n'"To unset the merge driver gen for one push*To unset the merge driver other for one push*"
# A driver that no attribute names, where what differs comes from a merge setting: git check-attr
# names none of those set here and none of git's own, so every one found is covered.
s_d06() { GEN_DRIVER=true gen_keys; git config merge.conflictStyle diff3; }
all_case d06 "a merge driver no attribute names, and a merge setting that changes the merge" s_d06 2 \
  "*"$'\n'"git check-attr merge filter names none of the merge drivers and filters found here for those files*"$'\n'"To unset the merge driver gen for one push*"
# Where an attributes file gives the differing files one of git's own merge drivers, and none set
# here, unsetting what is set here would change nothing: no command is given, and one sentence
# says which rule it is and in which file. The push is refused as before.
OWN_WORDS="No command is given, because none of the merge drivers and filters found here is used for those files: git check-attr gives them"
own_case() {   # $1 = id  $2 = what  $3 = setup  $4 = the attribute as the refusal gives it  $5 = where the refusal says the rule is
  all_case "$1" "$2" "$3" 0 \
    "*"$'\n'"$OWN_WORDS $4, which one of git's own merge drivers handles, by a rule in an attributes file ($5), so unsetting what was found here would change nothing."$'\n'"What to do: *"
  case "$(ask "$U_W" "${U_VARS[@]}")" in
    *"which one has to be unset is not known"*|*"To unset the "*) no "#3939 $1: with $2, the refusal neither says that which one to unset is not known nor says how to unset one" ;;
    *) ok ;;
  esac
}
s_d10() { lfs_keys; GEN_DRIVER=true gen_keys; git config merge.other.driver true; printf 'lib/conf.js merge=union\n' > .gitattributes; }
own_case d10 "two merge drivers and the filter lfs that no file uses, and the union driver named for the file" s_d10 "merge=union" ".gitattributes: lib/conf.js merge=union"
s_d11() { GEN_DRIVER=true gen_keys; printf '# a note\nconf.js merge=union\n' > lib/.gitattributes; }
own_case d11 "a merge driver no file uses, and the union driver named in a folder's attributes file" s_d11 "merge=union" "lib/.gitattributes: conf.js merge=union"
s_d12() { GEN_DRIVER=true gen_keys; printf 'lib/shared.js -merge\n' > .git/info/attributes; }
own_case d12 "a merge driver no file uses, and a rule in .git/info/attributes that takes the merge attribute away" s_d12 "-merge" ".git/info/attributes: lib/shared.js -merge"
# The rule can come from a tree, where no file holds it.
s_d13() { GEN_DRIVER=true gen_keys; printf 'lib/conf.js merge=union\n' > ../ga; git config attr.tree "$(printf '100644 blob %s\t.gitattributes\n' "$(git hash-object -w ../ga)" | git mktree)"; }
all_case d13 "a merge driver no file uses, and the union driver named by attributes read from a tree" s_d13 0 \
  "*"$'\n'"$OWN_WORDS merge=union, which one of git's own merge drivers handles, by a rule that was not found in an attributes file here, so unsetting what was found here would change nothing."$'\n'"What to do: *"
# The merge attribute set with no value hands the file to git's text driver, as merge=text does.
# A merge setting makes the two merges differ here, because the text driver alone would not.
s_d14() { GEN_DRIVER=true gen_keys; git config merge.conflictStyle diff3; printf 'lib/conf.js merge\n' > .gitattributes; }
own_case d14 "a merge driver no file uses, a merge setting that changes the merge, and the merge attribute set with no value" s_d14 "merge with no value" ".gitattributes: lib/conf.js merge"
# Where no attribute names a driver and merge.default names one of git's own, it is that setting
# and not git check-attr that names it, and the sentence says so.
s_d15() { GEN_DRIVER=true gen_keys; git config merge.default union; }
all_case d15 "a merge driver no file uses, and merge.default naming git's union driver" s_d15 0 \
  "*"$'\n'"No command is given, because none of the merge drivers and filters found here is used for those files: for a file git check-attr gives no merge attribute the setting merge.default names union, which one of git's own merge drivers handles, so unsetting a merge driver or a filter found here would change nothing."$'\n'"What to do: *"
case "$(ask "$U_W" "${U_VARS[@]}")" in
  *"git check-attr gives them"*|*"by a rule"*) no "#3939 d15: with merge.default naming git's union driver, the refusal does not say git check-attr gave the files that driver, nor name a rule" ;;
  *) ok ;;
esac
# ours is not one of git's own merge drivers: with no driver registered under that name git uses
# its text driver, as for any name nothing registers, and every one found is covered. A driver
# registered under the name is the one the file uses, and the only one covered.
s_d16() { GEN_DRIVER=true gen_keys; git config merge.conflictStyle diff3; printf 'lib/conf.js merge=ours\n' > .gitattributes; }
all_case d16 "a merge driver no file uses, a merge setting that changes the merge, and merge=ours with no driver of that name" s_d16 2 \
  "*"$'\n'"git check-attr merge filter names none of the merge drivers and filters found here for those files*"$'\n'"To unset the merge driver gen for one push*"
s_d17() { GEN_DRIVER=true gen_keys; git config merge.ours.driver true; printf 'lib/conf.js merge=ours\n' > .gitattributes; }
all_case d17 "a merge driver no file uses, and merge=ours with a driver registered under that name" s_d17 2 \
  "*"$'\n'"$ONLY_WORDS*"$'\n'"To unset the merge driver ours for one push*"
case "$(ask "$U_W" "${U_VARS[@]}")" in *"the merge driver gen"*) no "#3939 d17: no line says how to unset the merge driver gen, which no differing file uses" ;; *) ok ;; esac
# A driver hands the merge of two merge bases to the driver its recursive key names, so that one
# is covered with it.
s_d07() { gen_keys; git config merge.gen.recursive other; git config merge.other.driver "$EVIL"; git config merge.third.driver "$EVIL"; gen_attr; }
all_case d07 "a merge driver the file uses, the driver its recursive key names, and a third" s_d07 4 \
  "*"$'\n'"$ONLY_WORDS*"$'\n'"To unset the merge driver gen for one push*To unset the merge driver other for one push*"
case "$(ask "$U_W" "${U_VARS[@]}")" in *"the merge driver third"*) no "#3908 d07: no line says how to unset the merge driver third, which nothing names" ;; *) ok ;; esac
# Asking git which driver a file uses reads the index, and git runs the program core.fsmonitor
# names when it reads one. The refusal's words run no program the checkout holds.
fresh d08 s_d01
mmf_index_watcher "$U_W"; git -C "$U_W" status >/dev/null 2>&1
if [ "$(mmf_index_hook_runs "$U_W")" -gt 0 ]; then ok
else no "#3908 d08 fixture: the program core.fsmonitor names was meant to run when git reads the index in the checkout"; fi
mmf_index_hook_forget "$U_W"; d_sum="$(shasum "$U_W/.git/index" 2>/dev/null)"
d_ans="$(ask "$U_W" "${U_VARS[@]}")"
if [ "$(cmds_of "$d_ans" | grep -c .)" = 2 ]; then ok
else no "#3908 d08: with a program core.fsmonitor names, commands are still given only for the driver the file uses (got: ${d_ans:-nothing})"; fi
if [ "$(mmf_index_hook_runs "$U_W")" = 0 ] && [ -n "$d_sum" ] && [ "$(shasum "$U_W/.git/index" 2>/dev/null)" = "$d_sum" ]; then ok
else no "#3908 d08: asking which driver the files use runs no program core.fsmonitor names, and leaves the index as it was (ran $(mmf_index_hook_runs "$U_W") times)"; fi
# A path git printed in quotes is not the path's own text, and no list is no question: neither
# is asked, where a plain path is.
named_in() { ( cd "$U_W" && env "${U_VARS[@]}" bash -c '. "$1" && ps__attr_named "$2"' _ "$LIB" "$1" 2>/dev/null ); }   # $1 = the files
case $'\n'"$(named_in lib/shared.js)"$'\n' in *$'\n'"merge.gen"$'\n'*) ok ;; *) no "#3908 d09 fixture: asked for lib/shared.js alone, the driver gen is named (got: $(named_in lib/shared.js))" ;; esac
if named_in 'lib/shared.js'$'\n''"lib/caf\303\251.js"' >/dev/null; then no "#3908 d09: a list holding a path git printed in quotes is not asked"; else ok; fi
if named_in '' >/dev/null; then no "#3908 d09: an empty list of files is not asked"; else ok; fi

# With the file of words gone the push is refused all the same, in the same first line, and the
# refusal says which file to put back.
fresh w01 s_u01
ans="$(cd "$U_W" && env "${U_VARS[@]}" bash -c '. "$1" && ps_merged_apart "$2"' _ "$SCOPE_ONLY" "$START" 2>"$U_ROOT/err")"
if [ "$(sed -n 1p <<< "$ans")" = "$(ask "$U_W" "${U_VARS[@]}" | sed -n 1p)" ] && [ -n "$ans" ]; then ok
else no "#3908 with lib/merge-refusal-words.sh not loaded, the refusal's first line is the one it has with it loaded (got: ${ans:-nothing})"; fi
case "$ans" in
  "refuse PUSH BLOCKED: "*$'\n'*"lib/merge-refusal-words.sh, which says it, is not loaded."*) ok ;;
  *) no "#3908 with lib/merge-refusal-words.sh not loaded, the refusal names that file (got: ${ans:-nothing})" ;;
esac
if [ -z "$(cat "$U_ROOT/err" 2>/dev/null)" ]; then ok
else no "#3908 with lib/merge-refusal-words.sh not loaded, nothing is written on standard error (got: $(cat "$U_ROOT/err"))"; fi

# That file decides nothing, so a gate carries on without it: a push it would refuse for the merge
# is refused in the same first line, and any other push is judged exactly as with the file there.
# A gate that stopped, or let the push through unjudged, for a file of words would be a gate
# switched off by it.
gate_run() {   # $1 = a hooks folder  $2 = a work tree  $3 = the hook, check-style-guide.sh where none is named : that hook on a push there; sets G_RC and G_ERR
  local pay
  pay="$(python3 -c 'import json, sys; print(json.dumps({"session_id": "s", "cwd": sys.argv[1], "hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": {"command": "git push"}}))' "$2")"
  G_ERR="$(cd "$2" && printf '%s' "$pay" | env "HOME=$TMPROOT/home" "PATH=$PATH_BASE" bash "$1/${3:-check-style-guide.sh}" 2>&1 >/dev/null)"; G_RC=$?
}
NOWORDS="$TMPROOT/nowords"; mkdir -p "$NOWORDS"
cp "$DIR/check-style-guide.sh" "$NOWORDS/" && cp -R "$DIR/lib" "$NOWORDS/lib" && rm -f "$NOWORDS/lib/merge-refusal-words.sh"
fresh w02 s_u01
gate_run "$DIR" "$U_W"; with_rc="$G_RC"; with_err="$G_ERR"
case "$with_rc:$with_err" in
  2:"PUSH BLOCKED: This checkout does not merge as git merges"*) ok ;;
  *) no "#3908 fixture: check-style-guide.sh was meant to refuse a push whose merge a driver changed (exit $with_rc, said: ${with_err:0:300})" ;;
esac
gate_run "$NOWORDS" "$U_W"
if [ "$G_RC" = 2 ] && [ -n "$G_ERR" ] && [ "$(sed -n 1p <<< "$G_ERR")" = "$(sed -n 1p <<< "$with_err")" ]; then ok
else no "#3908 a gate with lib/merge-refusal-words.sh gone refuses that push in the same first line (exit $G_RC, said: ${G_ERR:0:300})"; fi
case "$G_ERR" in
  *"lib/merge-refusal-words.sh, which says it, is not loaded."*) ok ;;
  *) no "#3908 a gate with lib/merge-refusal-words.sh gone names that file in the refusal (said: ${G_ERR:0:300})" ;;
esac
# Every gate that reads the range refuses that push, in that first line: the ones that call
# ps_set_apart themselves and the ones that read the range through lib/push-changes.sh. The hook
# that advises is not one of them: on the same push it exits 0 and says in one line that the push
# got no advice.
range_gates_of() {   # $1 = a hooks folder : the hooks there that read the range, suites left out
  ( cd "$1" && { grep -l 'ps_set_apart' ./*.sh; grep -l '^[^#]*\. "\$HOOK_DIR/lib/push-changes\.sh"' ./*.sh; } 2>/dev/null | sed 's|^\./||' | grep -v '^test-' | sort -u )
}
range_gates="$(range_gates_of "$DIR")"
gates_seen=0
while IFS= read -r g; do
  [ -n "$g" ] || continue
  # The hook that advises has its own rows below.
  [ "$g" = lessons-advisory.sh ] && continue
  gates_seen=$((gates_seen+1))
  gate_run "$DIR" "$U_W" "$g"
  if [ "$g" = scanners-before-push.sh ]; then
    # It judges only a repository that holds payload/hooks/run-all-tests.sh, which this one does
    # not, so it leaves before it reads the range.
    if [ "$G_RC" = 0 ] && [ -z "$G_ERR" ] && [ ! -e "$U_W/payload/hooks/run-all-tests.sh" ]; then ok
    else no "#3939 $g leaves in silence a repository with no payload/hooks/run-all-tests.sh, before it reads the range (exit $G_RC, said: ${G_ERR:0:300})"; fi
    continue
  fi
  if [ "$G_RC" = 2 ] && [ "$(sed -n 1p <<< "$G_ERR")" = "$(sed -n 1p <<< "$with_err")" ]; then ok
  else no "#3939 $g refuses a push whose merge a driver changed, in the first line every gate gives (exit $G_RC, said: ${G_ERR:0:300})"; fi
done <<< "$range_gates"
# A gate that left the list would no longer be run above, and nothing would say so. So each hook
# known to read the range is seen in the list, the advising one too, and a hook is listed however
# it names ps_set_apart: one that handed the function its words another way is still run above,
# where it has to refuse.
for g in check-deferrals.sh check-style-guide.sh check-public-assets.sh check-duplication.sh check-grep-quiet-invert.sh \
         check-doc-issue-refs.sh require-tests-before-push.sh simplify-before-push.sh scanners-before-push.sh lessons-advisory.sh; do
  if grep -q -x "$g" <<< "$range_gates"; then ok
  else no "#3939 $g is among the hooks found to read the range, so the rows above ran it (found $gates_seen: ${range_gates//$'\n'/ })"; fi
done
RG="$TMPROOT/range-gates"; mkdir -p "$RG"
printf '%s\n' 'ps_set_apart "$mb"' > "$RG/plain-gate.sh"
printf '%s\n' 'set -- "$mb" advice; ps_set_apart "$@"' > "$RG/args-gate.sh"
printf '%s\n' '  if ! ps_set_apart "$mb" advice; then' > "$RG/word-gate.sh"
printf '%s\n' 'fn=ps_set_apart; "$fn" "$mb" advice' > "$RG/name-gate.sh"
printf '%s\n' '. "$HOOK_DIR/lib/push-changes.sh"' > "$RG/through-gate.sh"
printf '%s\n' 'ps_set_apart "$mb"' > "$RG/test-a-suite.sh"
printf '%s\n' 'echo nothing' > "$RG/other-hook.sh"
if [ "$(range_gates_of "$RG" | tr '\n' ' ')" = "args-gate.sh name-gate.sh plain-gate.sh through-gate.sh word-gate.sh " ]; then ok
else no "#3939 the hooks found to read the range are every one that names ps_set_apart, however it hands it its words, and every one that loads lib/push-changes.sh, with suites and other hooks left out (found: $(range_gates_of "$RG" | tr '\n' ' '))"; fi
gate_run "$DIR" "$U_W" lessons-advisory.sh
case "$G_RC:$G_ERR" in
  0:"LESSONS ADVISORY DID NOT RUN: lessons-advisory.sh could not tell what this push merges of the default branch from what the branch itself changed"*"so this push was not checked against the lessons.") ok ;;
  *) no "#3939 lessons-advisory.sh, which advises, does not refuse the push every gate refuses: it exits 0 and says the push got no advice (exit $G_RC, said: ${G_ERR:0:300})" ;;
esac
case "$G_ERR" in *$'\n'*|*"PUSH BLOCKED"*) no "#3939 lessons-advisory.sh says that in one line, and leaves the refusal to the gates (said: ${G_ERR:0:300})" ;; *) ok ;; esac
gate_run "$DIR" "$T/work"; with_rc="$G_RC"; with_err="$G_ERR"
gate_run "$NOWORDS" "$T/work"
if [ "$G_RC" = "$with_rc" ] && [ "$G_ERR" = "$with_err" ]; then ok
else no "#3908 a gate with lib/merge-refusal-words.sh gone judges a push with nothing set as it does with the file there (exit $with_rc with it and $G_RC without; said without: ${G_ERR:0:300})"; fi
# A copy of the file of words that lacks a function it calls. Bash's complaint about the missing
# function is that file's own noise: it never reaches standard error, where it would stand before
# the refusal's first line, and the push is refused in the same first line.
GAPWORDS="$TMPROOT/gapwords"; mkdir -p "$GAPWORDS"
cp "$DIR/check-style-guide.sh" "$GAPWORDS/" && cp -R "$DIR/lib" "$GAPWORDS/lib"
awk '/^ps__local_merge_settings\(\) \{/ { skip = 1 } !skip { print } skip && /^\}/ { skip = 0 }' "$DIR/lib/merge-refusal-words.sh" > "$GAPWORDS/lib/merge-refusal-words.sh"
if [ "$(grep -c '^ps__local_merge_settings()' "$DIR/lib/merge-refusal-words.sh")" = 1 ] \
   && [ "$(grep -c '^ps__local_merge_settings()' "$GAPWORDS/lib/merge-refusal-words.sh")" = 0 ] \
   && [ "$(grep -c '^ps__merged_refusal_rest()' "$GAPWORDS/lib/merge-refusal-words.sh")" = 1 ] \
   && bash -n "$GAPWORDS/lib/merge-refusal-words.sh" 2>/dev/null; then ok
else no "#3908 w03 fixture: the copy of lib/merge-refusal-words.sh was meant to lack ps__local_merge_settings and nothing else, and still to load"; fi
fresh w03 s_u01
ans="$(cd "$U_W" && env "${U_VARS[@]}" bash -c '. "$1" && . "$2" && ps_merged_apart "$3"' _ "$SCOPE_ONLY" "$GAPWORDS/lib/merge-refusal-words.sh" "$START" 2>"$U_ROOT/err")"
if [ -n "$ans" ] && [ "$(sed -n 1p <<< "$ans")" = "$(ask "$U_W" "${U_VARS[@]}" | sed -n 1p)" ]; then ok
else no "#3908 w03: with a function gone from lib/merge-refusal-words.sh, the refusal's first line is the one it has with the file whole (got: ${ans:-nothing})"; fi
if [ -z "$(cat "$U_ROOT/err" 2>/dev/null)" ]; then ok
else no "#3908 w03: with a function gone from lib/merge-refusal-words.sh, nothing is written on standard error (got: $(cat "$U_ROOT/err"))"; fi
gate_run "$DIR" "$U_W"; with_err="$G_ERR"
gate_run "$GAPWORDS" "$U_W"
if [ "$G_RC" = 2 ] && [ -n "$G_ERR" ] && [ "$(sed -n 1p <<< "$G_ERR")" = "$(sed -n 1p <<< "$with_err")" ]; then ok
else no "#3908 w03: a gate whose lib/merge-refusal-words.sh lacks a function refuses that push with the same first line on standard error, and nothing before it (exit $G_RC, said: ${G_ERR:0:300})"; fi
case "$G_ERR" in
  *"command not found"*) no "#3908 w03: a gate whose lib/merge-refusal-words.sh lacks a function shows none of bash's complaints about it (said: ${G_ERR:0:300})" ;;
  *) ok ;;
esac

# Every file that calls ps_set_apart as a gate does, and so can say the refusal, loads the file of
# words, and loads it as one it carries on without. The hook that advises hands the word advice,
# never says the refusal, and loads no words to say it with.
loaders=0; unloaded=""
for f in "$DIR"/*.sh "$DIR"/lib/*.sh; do
  case "${f##*/}" in test-*|push-scope.sh|merge-refusal-words.sh) continue ;; esac
  grep -q '^[^#]*ps_set_apart "[^"]*"[[:space:]]*$' "$f" || continue
  loaders=$((loaders+1))
  grep -q -E '^\. "\$(HOOK_DIR/lib|_PC_LIB)/merge-refusal-words\.sh" 2>/dev/null \|\| true$' "$f" || unloaded="$unloaded ${f##*/}"
done
if [ "$loaders" -gt 0 ] && [ -z "$unloaded" ]; then ok
else no "#3908 every file that calls ps_set_apart as a gate does loads lib/merge-refusal-words.sh, as a file it carries on without (found $loaders callers; not so:${unloaded:- none})"; fi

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
# The second time, the checkout is asked the same question with nothing held back, to compare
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
  *) no "#3939 the second merge is asked with the caller's own variables (variables: $(tr '\n' ' ' <<< "$names2"))" ;;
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
    *"This checkout does not merge as git merges"*|*"could not be compared"*|*"give differently"*) no "#3939 $what: the refusal blames no merge of the checkout's and names no differing file (got: $ans)" ;;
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
# Where the merge asked alone fails, no merge is asked for in the checkout, and the push is refused
# with the failed merge named.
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
# And where git cannot list the commits, asked alone or in the checkout, the reason says both.
NORL="$TMPROOT/norl"; mkdir -p "$NORL"
cat > "$NORL/git" <<FAKE
#!/bin/bash
for a in "\$@"; do [ "\$a" = rev-list ] && exit 128; done
exec "$REAL_GIT" "\$@"
FAKE
chmod +x "$NORL/git"
whole_case "a git that cannot list the commits anywhere: what git asked alone could not do" "git could not list the commits being pushed from this repository's objects alone" "PATH=$NORL:$PATH_BASE"
whole_case "a git that cannot list the commits anywhere: and that the checkout could not either" "asked in the checkout, git could not list them either (exit 128)" "PATH=$NORL:$PATH_BASE"
# The checkout says the range holds a merge and names the commit of main it reaches, and cannot
# say whether the pushed commit already held it. Judged whole, the line the branch put back
# (lib/undo.js) is in no diff from the pushed commit, so the push is refused there too.
NOANC="$TMPROOT/noanc"; mkdir -p "$NOANC"
cat > "$NOANC/git" <<FAKE
#!/bin/bash
for a in "\$@"; do [ "\$a" = --is-ancestor ] && exit 128; done
exec "$REAL_GIT" "\$@"
FAKE
chmod +x "$NOANC/git"
unasked_case "a git that cannot say whether the pushed commit held main's" "could not be read from this repository's objects alone" "$T/work" "PATH=$NOANC:$PATH_BASE"
case "$UNASKED_ANS" in
  *"could not say whether the last pushed commit already held it (exit 128)"*) ok ;;
  *) no "#3939 a git that cannot say whether the pushed commit held main's: the refusal says what the checkout could not say (got: ${UNASKED_ANS:-nothing})" ;;
esac
unasked_case "that git, and TMPDIR naming no folder" "a folder to ask git in could not be made" "$T/work" "PATH=$NOANC:$PATH_BASE" "TMPDIR=$TMPROOT/nowhere"
# A partial clone holds every commit and lacks files until git first reads them in the checkout.
# Git asked alone has no remote to fetch from, so the merge fails there, and --unshallow has
# nothing to bring in. The refusal gives the command that does bring them in, which is then run
# here, in a real clone of each kind.
PSRC="$TMPROOT/partial-src"; cp -R "$T" "$PSRC"
git -C "$PSRC/work" config uploadpack.allowFilter true; git -C "$PSRC/work" config uploadpack.allowAnySHA1InWant true
partial_case() {   # $1 = what  $2 = the clone's filter
  local what="$1" w="$TMPROOT/partial.$RANDOM$RANDOM" ans lacks
  git clone -q "--filter=$2" --branch feat "file://$PSRC/work" "$w" >/dev/null 2>&1
  git -C "$w" update-ref refs/remotes/origin/main "$M" 2>/dev/null
  git -C "$w" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main 2>/dev/null
  lacks="$(git -C "$w" rev-list --objects --missing=print "$START" "$M" 2>/dev/null)"
  case $'\n'"$lacks" in
    *$'\n'"?"*) ok ;;
    *) no "#3939 $what fixture: the clone was meant to lack files the merge of main reads"; return 0 ;;
  esac
  ans="$(cd "$w" && env "HOME=$HOME" "PATH=$PATH_BASE" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$START" 2>/dev/null)"
  case "$ans" in
    "refuse PUSH BLOCKED: This push merges "*"git merge-tree could not work out the merge"*"this is a partial clone"*"git merge-tree $START $M, run here"*"then push again.") ok ;;
    *) no "#3939 $what: the push is refused, and the refusal gives the command that fetches what the merge reads (got: ${ans:-nothing})" ;;
  esac
  case "$ans" in
    *"--unshallow"*|*"use a newer git"*) no "#3939 $what: the refusal gives no command meant for another kind of clone (got: $ans)" ;;
    *) ok ;;
  esac
  ( cd "$w" && env "HOME=$HOME" "PATH=$PATH_BASE" git merge-tree "$START" "$M" ) >/dev/null 2>&1
  ans="$(cd "$w" && env "HOME=$HOME" "PATH=$PATH_BASE" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$START" 2>/dev/null)"
  if [ "$ans" = "apart $PLAIN $M" ]; then ok
  else no "#3939 $what: with the refusal's command run, the merge is worked out alone (wanted: apart ${PLAIN:0:12} ${M:0:12}; got: ${ans:-nothing})"; fi
}
partial_case "a blobless partial clone" blob:none
partial_case "a treeless partial clone" tree:0
# The same failure where git says the clone is shallow: the refusal says so and gives the command
# for a shallow clone, and none for another kind. The shallow file names the first commit, which
# has no parent, so it cuts nothing off and only the merge asked alone fails.
SHF="$TMPROOT/shallow-file"; cp -R "$T/work" "$SHF"
git -C "$SHF" rev-list --max-parents=0 HEAD > "$SHF/.git/shallow" 2>/dev/null
if [ "$(git -C "$SHF" rev-parse --is-shallow-repository 2>/dev/null)" = true ]; then ok
else no "#3939 fixture: with a shallow file git was meant to say the repository is shallow"; fi
UC_TODO="this is a shallow clone (git rev-parse --is-shallow-repository says true), and git fetch --unshallow origin" unasked_case "a shallow clone, and a merge that fails when asked alone" "git merge-tree could not work out the merge" "$SHF" "PATH=$LONEMT:$PATH_BASE"
case "$UNASKED_ANS" in
  *"use a newer git"*|*"partial clone"*) no "#3939 a shallow clone, and a merge that fails when asked alone: the refusal gives no command meant for another kind of clone (got: $UNASKED_ANS)" ;;
  *) ok ;;
esac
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
# The gates find the start of the range before they ask for the merge. A replace ref must not be
# able to move that start: one that makes the pushed commit read as HEAD would put the branch's own
# commit before the range, where no gate reads it.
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
# The first question asked alone is whether the range holds a merge. A git that fails there has
# not said the range merges nothing, so the range is not judged whole on its silence.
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
# git asked alone reads no object there and builds no tree. A push that merges main is refused,
# and the refusal names the object format.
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
  "PUSH BLOCKED: This checkout does not merge as git merges from the repository's objects alone"*"a merge driver (merge.evil.driver)"*"then push again"*) ok ;;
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
# The hook that advises must not end a push here, so it hands a second word, advice. Where the answer is
# the refusal the function then says nothing, ends nothing, names no start and answers with status
# 1; any other answer is the one a gate reads. Any other second word is a gate's call.
set_apart_word() {   # $1 = a repository  $2 = the start  $3 = the second word : prints the status and what the caller would read, then REACHED
  ( cd "$1" && env "HOME=$HOME" "PATH=$PATH_BASE" bash -c '. "$1" && ps_set_apart "$2" "$3"; printf "%s|%s|%s|%s|REACHED\n" "$?" "$PS_APART_FROM" "$PS_APART_MERGED" "$PS_APART_WHOLE"' _ "$LIB" "$2" "$3" )
}
out="$(set_apart_word "$DRV" "$START" advice 2>"$TMPROOT/sa.err")"; rc=$?
if [ "$rc" -eq 0 ] && [ "$out" = "1||||REACHED" ] && [ ! -s "$TMPROOT/sa.err" ]; then ok
else no "#3939 ps_set_apart with the word advice, a merge driver set: nothing is said, nothing is ended, no start is named and the status is 1 (exit $rc, got: ${out:-nothing}; said: $(cat "$TMPROOT/sa.err"))"; fi
out="$(set_apart_word "$T/work" "$START" advice 2>"$TMPROOT/sa.err")"; rc=$?
if [ "$rc" -eq 0 ] && [ "$out" = "0|$PLAIN|$M||REACHED" ] && [ ! -s "$TMPROOT/sa.err" ]; then ok
else no "#3939 ps_set_apart with the word advice, nothing set: the answer is the one a gate reads, with status 0 (exit $rc, got: ${out:-nothing}; said: $(cat "$TMPROOT/sa.err"))"; fi
out="$(set_apart_word "$DRV" "$START" advise 2>"$TMPROOT/sa.err")"; rc=$?
if [ "$rc" -eq 2 ] && [ -z "$out" ] && [ -s "$TMPROOT/sa.err" ]; then ok
else no "#3939 ps_set_apart with any other second word, a merge driver set: the hook ends there with exit 2, as with none (exit $rc, got: ${out:-nothing})"; fi

# No gate asks for the shared answer itself. A file that calls ps_merged_apart and reads the answer
# has a refusal branch of its own to leave out, and one that calls ps_set_apart inside a command
# substitution ends a subshell and carries on. So outside the library and the test suites, nothing
# under payload calls ps_merged_apart, and nothing calls ps_set_apart where its exit is lost. The
# second word that keeps the function from ending a push is the advising hook's alone: a gate
# that handed one over would let through the push it exists to refuse.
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
      /ps_set_apart[[:space:]]+("[^"]*"|[^[:space:]"]+)[[:space:]]+[^[:space:];#)}|&<>]/ && f != "hooks/lessons-advisory.sh" { print f ": hands ps_set_apart a second word: " $0 }
      /ps_set_apart/ && f == "hooks/lib/push-scope.sh" && $0 !~ /^ps_set_apart\(\) \{/ { print f ": names ps_set_apart in the library on a line that is not its definition: " $0 }
      /ps_set_apart/ && f == "hooks/lessons-advisory.sh" && $0 != "  if ! ps_set_apart \"$mb\" advice; then" { print f ": names ps_set_apart on a line that is not the advising hook'"'"'s one call: " $0 }
      /ps_set_apart/ && f != "hooks/lib/push-scope.sh" && f != "hooks/lessons-advisory.sh" && $0 !~ /^[[:space:]]*ps_set_apart "\$[A-Za-z_]+"$/ { print f ": names ps_set_apart on a line that is not a gate'"'"'s one call: " $0 }
    ' "$f"
  done <<< "$(grep -rIl -e ps_merged_apart -e ps_set_apart "$1" 2>/dev/null)"
}
PAYLOAD="$(cd "$DIR/.." && pwd)"
faults="$(set_apart_faults "$PAYLOAD")"
if [ -z "$faults" ]; then ok
else no "#3939 a file under payload reads the shared answer without the one refusal: $faults"; fi
# Each gate that reads the range is seen to reach it, so the scan above is about something.
for f in hooks/check-deferrals.sh hooks/check-style-guide.sh hooks/check-public-assets.sh hooks/check-duplication.sh \
         hooks/check-grep-quiet-invert.sh hooks/lib/push-changes.sh; do
  if [ "$(awk '!/^[[:space:]]*#/ && /^[[:space:]]*ps_set_apart "\$[A-Za-z_]+"$/ { n++ } END { print n + 0 }' "$PAYLOAD/$f" 2>/dev/null)" = 1 ]; then ok
  else no "#3939 $f calls ps_set_apart once, on a line of its own"; fi
done
# The hook that advises is seen to ask once, with the word, and to read the status it gets back.
if [ "$(awk '!/^[[:space:]]*#/ && /ps_set_apart/ { n++ } END { print n + 0 }' "$PAYLOAD/hooks/lessons-advisory.sh" 2>/dev/null)" = 1 ] \
   && grep -q -x '  if ! ps_set_apart "\$mb" advice; then' "$PAYLOAD/hooks/lessons-advisory.sh"; then ok
else no "#3939 hooks/lessons-advisory.sh calls ps_set_apart once, with the word advice, as the test of an if"; fi
# The scan is seen to fire (L1), on each fault it names, and to leave a comment and a suite alone.
SA="$TMPROOT/set-apart-scan"; mkdir -p "$SA/hooks/lib"
printf '%s\n' '# ps_merged_apart in a comment is not a call' 'ps_set_apart "$mb"' > "$SA/hooks/good-gate.sh"
printf '%s\n' 'apart="$(ps_merged_apart "$mb")"' > "$SA/hooks/test-some-gate.sh"
printf '%s\n' 'ps_set_apart() {' '  ans="$(ps_merged_apart "${1:-}")"' '}' > "$SA/hooks/lib/push-scope.sh"
printf '%s\n' '  if ! ps_set_apart "$mb" advice; then' > "$SA/hooks/lessons-advisory.sh"
if [ -z "$(set_apart_faults "$SA")" ]; then ok
else no "#3939 the scan leaves alone a comment, a test suite, a gate calling ps_set_apart, the advising hook's call with its word and the library's own one call: $(set_apart_faults "$SA")"; fi
printf '%s\n' 'apart="$(ps_merged_apart "$mb")"' > "$SA/hooks/old-gate.sh"
printf '%s\n' 'x="$(ps_set_apart "$mb")"' > "$SA/hooks/sub-gate.sh"
printf '%s\n' '( ps_set_apart "$mb" )' > "$SA/hooks/paren-gate.sh"
printf '%s\n' 'ps_set_apart "$mb" | cat' > "$SA/hooks/pipe-gate.sh"
printf '%s\n' '  if ! ps_set_apart "$mb" advice; then' > "$SA/hooks/word-gate.sh"
printf '%s\n' 'ps_set_apart "$mb" "$how"' > "$SA/hooks/var-gate.sh"
printf '%s\n' 'ps_other() {' '  ps_merged_apart "$1"' '}' >> "$SA/hooks/lib/push-scope.sh"
faults="$(set_apart_faults "$SA")"
for f in "hooks/old-gate.sh: calls ps_merged_apart itself" "hooks/sub-gate.sh: ps_set_apart where its exit is lost" \
         "hooks/paren-gate.sh: ps_set_apart in a subshell" "hooks/pipe-gate.sh: ps_set_apart where its exit is lost" \
         "hooks/word-gate.sh: hands ps_set_apart a second word" "hooks/var-gate.sh: hands ps_set_apart a second word" \
         "hooks/lib/push-scope.sh: a second caller of ps_merged_apart in the library"; do
  case "$faults" in *"$f"*) ok ;; *) no "#3939 the scan fires on: $f (it found: ${faults:-nothing})" ;; esac
done
# A second word can be handed over in ways no pattern for one reads: all the arguments, a list in
# a variable, an array, quotes inside the first word, the function's name in a variable, eval. So
# the scan takes any line that names the function and is not a gate's one call for a fault.
sa_put() { printf '%s\n' "$2" > "$SA/hooks/$1.sh"; }   # $1 = the file's name  $2 = its line
sa_put way-literal 'ps_set_apart "$mb" advice'
sa_put way-variable 'ps_set_apart "$mb" "$how"'
printf '%s\n' 'ps_set_apart "$mb" \' '  advice' > "$SA/hooks/way-continued.sh"
sa_put way-all-arguments 'ps_set_apart "$@"'
sa_put way-unquoted-list 'ps_set_apart $args'
sa_put way-array 'ps_set_apart "${a[@]}"'
sa_put way-nested-quotes 'ps_set_apart "$(printf "%s" "$mb")" advice'
sa_put way-name-in-variable 'fn=ps_set_apart; "$fn" "$mb" advice'
sa_put way-eval 'eval "ps_set_apart \"\$mb\" advice"'
sa_put way-brace-default 'ps_set_apart "$mb" ${HOW:-advice}'
sa_put way-tab-between 'ps_set_apart "$mb"'$'\t''advice'
sa_put way-if-form 'if ! ps_set_apart "$mb" advice; then :; fi'
sa_put way-or-form 'ps_set_apart "$mb" advice || true'
sa_put way-single-quoted "ps_set_apart '\$mb' advice"
sa_put way-wrapper 'my_apart() { ps_set_apart "$1" "$2"; }'
sa_put way-redirect-then-word 'ps_set_apart "$mb" 2>/dev/null advice'
faults="$(set_apart_faults "$SA")"
ways=0
for f in "$SA"/hooks/way-*.sh; do
  f="${f##*/}"; ways=$((ways+1))
  case "$faults" in *"hooks/$f: names ps_set_apart on a line that is not a gate's one call"*) ok ;; *) no "#3939 the scan fires on a second word handed over as in $f: $(head -1 "$SA/hooks/$f") (it found: ${faults:-nothing})" ;; esac
done
if [ "$ways" = 16 ]; then ok; else no "#3939 fixture: sixteen ways of handing a second word were meant to be put to the scan (put: $ways)"; fi
# The advising hook's one line is the only one it may hold, and the library's only the definition.
printf '%s\n' '  if ! ps_set_apart "$mb" "$word"; then' > "$SA/hooks/lessons-advisory.sh"
printf '%s\n' 'ps_quiet() { ps_set_apart "$1" advice; }' >> "$SA/hooks/lib/push-scope.sh"
faults="$(set_apart_faults "$SA")"
for f in "hooks/lessons-advisory.sh: names ps_set_apart on a line that is not the advising hook's one call" \
         "hooks/lib/push-scope.sh: names ps_set_apart in the library on a line that is not its definition"; do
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

# ---- what the checkout says of the history is compared too (claude-config#3939) -----------------------
# The merge is not the only answer a local setting can change. A graft or a replace ref can make
# the checkout say the push merges a commit of main it never merged, or hide a merge it made, and a
# gate that reads the history in the checkout then judges another range than one that reads the
# objects alone. So what the checkout says the push merges is compared with what git asked alone
# says, and where the two differ the push is refused, with what was found and how to take it away.
# Each case then does what its refusal says, and the answer is the one git gives with nothing set.
hist_repo() {   # $1 = the folder  $2 = never | older | other | viaother: what the branch did with main
  mkdir -p "$1"
  (
    g init -q --bare -b main "$1/origin.git"
    g init -q -b main "$1/work"
    cd "$1/work" || exit 1
    mkdir -p lib notes
    shared "" "" "" > lib/shared.js; printf 'notes\n' > notes/n.md
    g add lib notes && g commit -qm init
    g remote add origin "$1/origin.git" && g push -qu origin main && g remote set-head origin main
    g checkout -qb feat
    shared "export const s1 = 11;" "" "" > lib/shared.js
    g add lib && g commit -qm "feat edits"
    case "$2" in
      never)   # main moves on and the branch never merges it
        g push -qu origin feat ;;
      older)   # the branch merges an older commit of main, and main then moves on
        g push -qu origin feat
        g checkout -q main; printf 'export const m1 = 1;\n' > lib/m1.js; g add lib && g commit -qm "main, older" && g push -q origin main
        g checkout -q feat; g merge -q --no-edit origin/main ;;
      other)   # main was merged and pushed; the range merges another branch, and main then moves on
        g checkout -q main; printf 'export const m1 = 1;\n' > lib/m1.js; g add lib && g commit -qm "main, older" && g push -q origin main
        g checkout -q feat; g merge -q --no-edit origin/main; g push -qu origin feat
        g checkout -qb other; printf 'other notes\n' > notes/o.md; g add notes && g commit -qm "another branch"
        g checkout -q feat; g merge -q --no-ff --no-edit other ;;
      viaother)   # as other, with the other branch cut from main, so it holds main's merged commit itself
        g checkout -q main; printf 'export const m1 = 1;\n' > lib/m1.js; g add lib && g commit -qm "main, older" && g push -q origin main
        g checkout -q feat; g merge -q --no-edit origin/main; g push -qu origin feat
        g checkout -qb other origin/main; printf 'other notes\n' > notes/o.md; g add notes && g commit -qm "another branch, cut from main"
        g checkout -q feat; g merge -q --no-ff --no-edit other ;;
    esac
    g checkout -q main
    shared "" "" "export const s8 = 80;" > lib/shared.js
    g add lib && g commit -qm "main moves on, never merged" && g push -q origin main
    g checkout -q feat
    printf 'more notes\n' >> notes/n.md
    g add notes && g commit -qm "feat own note, not pushed"
  ) >"$1/build.log" 2>&1
}
hist_ids() {   # $1 = the folder : H_S the pushed commit, H_M main's newest, H_C HEAD, H_X the newest merge in the range
  H_S="$(git -C "$1/work" rev-parse --verify --quiet '@{u}' 2>/dev/null)"
  H_M="$(git -C "$1/work" rev-parse --verify --quiet origin/main 2>/dev/null)"
  H_C="$(git -C "$1/work" rev-parse --verify --quiet HEAD 2>/dev/null)"
  H_X="$(git -C "$1/work" rev-list --merges -n 1 "$H_S..$H_C" 2>/dev/null)"
}
hist_plain() {   # $1 = a work tree  $2... = variables : what git asked plainly there says of the range and of main
  local w="$1"; shift
  ( cd "$w" && env "$@" git rev-list --parents "$H_S..$H_C" 2>/dev/null; printf 'exit %s\n' "$?"; env "$@" git merge-base "$H_M" "$H_C" 2>/dev/null )
}
HIST_SAID="refuse PUSH BLOCKED: This checkout does not read the history being pushed as the repository's objects alone give it"
history_case() {   # $1 = id  $2 = what  $3 = the folder to copy  $4 = setup, run in the copy  $5 = what the refusal names  $6 = what it says to do  $7 = that remedy, run in the copy, or nothing  $8 = the answer once it is done
  local id="$1" what="$2" src="$3" setup="$4" named="$5" todo="$6" remedy="$7" after="${8:-}" root="$TMPROOT/hist.$1" w ans err out rc line
  local -a vars=()
  w="$root/work"; mkdir -p "$root/home"
  cp -R "$src/work" "$w" && cp -R "$src/origin.git" "$root/origin.git"
  git -C "$w" remote set-url origin "$root/origin.git"
  hist_ids "$root"
  ( cd "$w" && HOME="$root/home" "$setup" ) >"$root/setup.log" 2>&1
  vars=("HOME=$root/home" "PATH=$PATH_BASE")
  if [ -f "$root/env" ]; then while IFS= read -r line; do vars+=("$line"); done < "$root/env"; fi
  # The fixture: asked plainly in the copy, git does not say of the history what it says in the
  # repository copied. Without that a case could pass on a refusal for something else.
  if [ "$(hist_plain "$w" "${vars[@]}")" != "$(hist_plain "$src/work" "HOME=$HOME" "PATH=$PATH_BASE")" ]; then ok
  else no "#3939 $id fixture: $what was meant to change what git, asked plainly in the checkout, says of the history"; fi
  ans="$(cd "$w" && env "${vars[@]}" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$H_S" 2>"$root/err")"
  err="$(cat "$root/err" 2>/dev/null)"
  HIST_ANS="$ans"
  case $'\n'"$ans" in
    *$'\n'"apart "*|*$'\n'"whole "*) no "#3939 $id: with $what, the answer names no tree to judge from and no range judged whole (got: $ans)" ;;
    $'\n'"$HIST_SAID"*) ok ;;
    *) no "#3939 $id: with $what, the push is refused for a history the checkout reads differently (got: ${ans:-nothing})" ;;
  esac
  if [ -z "$err" ]; then ok; else no "#3939 $id: with $what, the refusal is the answer itself, with nothing on standard error (got: $err)"; fi
  case "$ans" in *"$named"*) ok ;; *) no "#3939 $id: with $what, the refusal names \"$named\" (got: ${ans:-nothing})" ;; esac
  case "$ans" in *"What to do: "*"$todo"*"push again"*) ok ;; *) no "#3939 $id: with $what, the refusal says what to do, with \"$todo\" (got: ${ans:-nothing})" ;; esac
  # It blames no merge setting: nothing here says the merges differ.
  case "$ans" in
    *"changes how this checkout merges"*|*"give differently"*|*"a merge driver"*) no "#3939 $id: with $what, the refusal blames no merge setting and names no differing file (got: $ans)" ;;
    *) ok ;;
  esac
  out="$(cd "$w" && env "${vars[@]}" bash -c '. "$1" && ps_set_apart "$2"; printf "%s|%s|%s|REACHED\n" "$PS_APART_FROM" "$PS_APART_MERGED" "$PS_APART_WHOLE"' _ "$LIB" "$H_S" 2>"$root/err")"; rc=$?
  if [ "$rc" -eq 2 ] && [ -z "$out" ]; then ok
  else no "#3939 $id: with $what, through ps_set_apart the hook ends with exit 2 and the gate reads no start (exit $rc, got: ${out:-nothing})"; fi
  [ -n "$remedy" ] || return 0
  ( cd "$w" && for line in "${vars[@]}"; do export "${line?}"; done && "$remedy" ) >"$root/remedy.log" 2>&1
  ans="$(cd "$w" && env "${vars[@]}" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$H_S" 2>/dev/null)"
  if [ "$ans" = "$after" ]; then ok
  else no "#3939 $id: with $what, doing what the refusal says gives the answer git gives with nothing set (wanted: ${after:-nothing}; got: ${ans:-nothing})"; fi
}
HN="$TMPROOT/hist-never"; hist_repo "$HN" never; hist_ids "$HN"
if [ -n "$H_S" ] && [ -n "$H_M" ] && [ -z "$H_X" ] && [ "$(git -C "$HN/work" rev-list --count "$H_S..$H_C" 2>/dev/null)" = 1 ] \
   && ! git -C "$HN/work" merge-base --is-ancestor "$H_M" "$H_C" 2>/dev/null; then ok
else no "#3939 fixture: the branch was meant to hold one unpushed commit and never to have merged main's newest (see $HN/build.log)"; fi
# The control: with nothing set there is nothing to set apart, and nothing is refused.
ans="$(cd "$HN/work" && env "HOME=$HOME" "PATH=$PATH_BASE" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$H_S" 2>&1)"
if [ -z "$ans" ]; then ok; else no "#3939 control: a push that never merged main, nothing set: there is nothing to set apart (got: $ans)"; fi
# A graft that leaves every commit the parents it has changes no answer, and refuses nothing.
HSAME="$TMPROOT/hist-same"; cp -R "$HN" "$HSAME"
printf '%s %s\n' "$H_C" "$H_S" > "$HSAME/work/.git/info/grafts"
ans="$(cd "$HSAME/work" && env "HOME=$HOME" "PATH=$PATH_BASE" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$H_S" 2>&1)"
if [ -s "$HSAME/work/.git/info/grafts" ] && [ -z "$ans" ]; then ok
else no "#3939 a graft that gives a commit the parent it already has: nothing is refused (got: $ans)"; fi
GRAFT_TODO="Move the grafts file"
REPLACE_TODO="git replace -d"
s_h01() { mkdir -p .git/info; printf '%s %s %s\n' "$H_C" "$H_S" "$H_M" > .git/info/grafts; }
u_h01() { mv .git/info/grafts ../grafts.aside; }
s_h02() { g replace --graft "$H_C" "$H_S" "$H_M"; }
u_h02() { git replace -d "$H_C"; }
s_h03() { printf '%s %s %s\n' "$H_C" "$H_S" "$H_M" > ../grafts; envfile "GIT_GRAFT_FILE=$PWD/../grafts"; }
u_h03() { mv ../grafts ../grafts.aside; }
s_h04() { g replace --graft "$H_C" "$H_S" "$H_M"; git update-ref "refs/other/$H_C" "$(git rev-parse "refs/replace/$H_C")"; git update-ref -d "refs/replace/$H_C"; envfile "GIT_REPLACE_REF_BASE=refs/other/"; }
s_h07() { g replace --graft "$H_C" "$H_S" "$H_M"; git pack-refs --all; }
history_case h01 "a grafts file giving the own commit main's newest as a second parent" "$HN" s_h01 "a graft (.git/info/grafts)" "$GRAFT_TODO" u_h01 ""
history_case h02 "git replace --graft giving the own commit main's newest as a second parent" "$HN" s_h02 "a replace ref (git replace -l)" "$REPLACE_TODO" u_h02 ""
history_case h03 "the same graft in the file GIT_GRAFT_FILE names" "$HN" s_h03 "a graft (the file GIT_GRAFT_FILE names)" "$GRAFT_TODO" u_h03 ""
history_case h04 "the same replace ref under the namespace GIT_REPLACE_REF_BASE names" "$HN" s_h04 "a replace ref (git replace -l)" "$REPLACE_TODO" u_h02 ""
history_case h07 "the same replace ref, packed" "$HN" s_h07 "a replace ref (git replace -l)" "$REPLACE_TODO" u_h02 ""
# A real merge of an older commit of main, which a graft says was a merge of main's newest. Both
# sides set a merge apart, from different commits of main.
HO="$TMPROOT/hist-older"; hist_repo "$HO" older; hist_ids "$HO"
HO_M1="$(git -C "$HO/work" merge-base "$H_M" "$H_C" 2>/dev/null)"
HO_OUT="$(git -C "$HO/work" merge-tree --write-tree --no-messages "$H_S" "$HO_M1" 2>/dev/null)"
if [ -n "$H_X" ] && [ -n "$HO_M1" ] && [ "$HO_M1" != "$H_M" ] && [ -n "${HO_OUT%%$'\n'*}" ]; then ok
else no "#3939 fixture: the branch was meant to merge an older commit of main than its newest (see $HO/build.log)"; fi
ans="$(cd "$HO/work" && env "HOME=$HOME" "PATH=$PATH_BASE" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$H_S" 2>&1)"
if [ "$ans" = "apart ${HO_OUT%%$'\n'*} $HO_M1" ]; then ok
else no "#3939 control: an older commit of main merged, nothing set: that merge is set apart (got: ${ans:-nothing})"; fi
s_h05() { mkdir -p .git/info; printf '%s %s %s\n' "$H_X" "$H_S" "$H_M" > .git/info/grafts; }
history_case h05 "a graft saying the merge of an older commit of main was of main's newest" "$HO" s_h05 "a graft (.git/info/grafts)" "$GRAFT_TODO" u_h01 "apart ${HO_OUT%%$'\n'*} $HO_M1"
# Main was merged and pushed; the range merges another branch, and a graft gives that merge
# main's newest commit as one more parent.
HB="$TMPROOT/hist-other"; hist_repo "$HB" other; hist_ids "$HB"
if [ -n "$H_X" ] && git -C "$HB/work" merge-base --is-ancestor "$(git -C "$HB/work" merge-base "$H_M" "$H_C" 2>/dev/null)" "$H_S" 2>/dev/null; then ok
else no "#3939 fixture: the range was meant to merge another branch, with main's merged commit already pushed (see $HB/build.log)"; fi
ans="$(cd "$HB/work" && env "HOME=$HOME" "PATH=$PATH_BASE" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$H_S" 2>&1)"
if [ -z "$ans" ]; then ok; else no "#3939 control: another branch merged, nothing set: there is nothing to set apart (got: $ans)"; fi
s_h06() { mkdir -p .git/info; printf '%s %s %s %s\n' "$H_X" "$(git rev-parse "$H_X^1")" "$(git rev-parse "$H_X^2")" "$H_M" > .git/info/grafts; }
history_case h06 "a graft giving a merge of another branch main's newest commit as a parent" "$HB" s_h06 "a graft (.git/info/grafts)" "$GRAFT_TODO" u_h01 ""
# A branch that shares no commit with main, whose range merges another branch: asked alone git
# finds nothing of main to set apart, and a graft gives that merge main's commit as a parent.
HU="$TMPROOT/hist-unrelated"; mkdir -p "$HU"
(
  g init -q --bare -b main "$HU/origin.git"
  g init -q -b main "$HU/work"
  cd "$HU/work" || exit 1
  printf 'main\n' > main.txt; g add main.txt && g commit -qm "main, its own root"
  g remote add origin "$HU/origin.git" && g push -qu origin main && g remote set-head origin main
  g checkout -q --orphan feat && g rm -rfq .
  mkdir -p notes; printf 'notes\n' > notes/n.md; g add notes && g commit -qm "feat, its own root" && g push -qu origin feat
  g checkout -qb other; printf 'other notes\n' > notes/o.md; g add notes && g commit -qm "another branch"
  g checkout -q feat; g merge -q --no-ff --no-edit other
  printf 'more notes\n' >> notes/n.md; g add notes && g commit -qm "feat own note, not pushed"
) >"$HU/build.log" 2>&1
hist_ids "$HU"
git -C "$HU/work" merge-base "$H_M" "$H_C" >/dev/null 2>&1; hu_rc=$?
if [ -n "$H_X" ] && [ "$hu_rc" = 1 ]; then ok
else no "#3939 fixture: the branch was meant to merge another branch and share no commit with main (merge-base exit $hu_rc; see $HU/build.log)"; fi
ans="$(cd "$HU/work" && env "HOME=$HOME" "PATH=$PATH_BASE" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$H_S" 2>&1)"
if [ -z "$ans" ]; then ok; else no "#3939 control: no commit in common with main, nothing set: there is nothing to set apart (got: $ans)"; fi
history_case h11 "a graft giving a merge main's commit as a parent, on a branch that shares no commit with main" "$HU" s_h06 "a graft (.git/info/grafts)" "$GRAFT_TODO" u_h01 ""
# The other way round: a graft that hides the merge the branch really made. Asked alone git sets
# the merge apart, and asked in the checkout it sees no merge at all.
s_h08() { mkdir -p .git/info; printf '%s %s\n' "$H_X" "$(git rev-parse "$H_X^1")" > .git/info/grafts; }
history_case h08 "a graft that hides the merge of main the branch made" "$T" s_h08 "a graft (.git/info/grafts)" "$GRAFT_TODO" u_h01 "apart $PLAIN $M"
# A checkout that cannot answer has not said the same: asked alone git answers, and nothing says
# the checkout agrees.
HERERL="$TMPROOT/hererl"; mkdir -p "$HERERL"
cat > "$HERERL/git" <<FAKE
#!/bin/bash
case "\${GIT_DIR:-}" in */ps-merge.*) ;; *) for a in "\$@"; do [ "\$a" = rev-list ] && exit 128; done ;; esac
exec "$REAL_GIT" "\$@"
FAKE
chmod +x "$HERERL/git"
s_h09() { envfile "PATH=$HERERL:$PATH_BASE"; }
history_case h09 "a git that cannot list the commits when asked in the checkout, a push that merged main" "$T" s_h09 "could not list the commits being pushed (exit 128)" "To look:" "" ""
history_case h10 "that git, a push that never merged main" "$HN" s_h09 "could not list the commits being pushed (exit 128)" "To look:" "" ""
case "$HIST_ANS" in
  *"Which setting it is could not be told from here"*) ok ;;
  *) no "#3939 h10: with nothing found in the checkout the refusal says so, and names no setting (got: ${HIST_ANS:-nothing})" ;;
esac
# Only exit 1 from the checkout's merge-base says the branch shares no commit with main; any other
# failure has said nothing, so it is not agreement with git asked alone. A graft claims a merge of
# main that git asked alone does not see, and the checkout's merge-base of main and HEAD fails.
HEREMB="$TMPROOT/heremb"; mkdir -p "$HEREMB"
cat > "$HEREMB/git" <<FAKE
#!/bin/bash
case "\${GIT_DIR:-}" in */ps-merge.*) ;; *) [ "\$1" = merge-base ] && [ "\$#" = 3 ] && [ "\${#2}" = 40 ] && [ "\${#3}" = 40 ] && exit 128 ;; esac
exec "$REAL_GIT" "\$@"
FAKE
chmod +x "$HEREMB/git"
s_h12() { s_h01; envfile "PATH=$HEREMB:$PATH_BASE"; }
history_case h12 "a graft claiming a merge of main, and a git whose merge-base of two commits fails when asked in the checkout" "$HN" s_h12 "a graft (.git/info/grafts)" "$GRAFT_TODO" u_h01 ""
case "$HIST_ANS" in
  *"could not say which commit of "*" the push merges (exit 128)"*) ok ;;
  *) no "#3939 h12: the refusal says the checkout could not say which commit of main the push merges, with git's exit (got: ${HIST_ANS:-nothing})" ;;
esac
# A replace ref can change only the last of the three answers: the same merge in the range, the
# same commit of main reached, and the checkout no longer sees that the pushed commit held it. The
# pushed commit is the branch's merge of main, which the replace ref makes single parent; the
# range merges another branch cut from main, which reaches main's commit without it.
HV="$TMPROOT/hist-viaother"; hist_repo "$HV" viaother; hist_ids "$HV"
if [ -n "$(git -C "$HV/work" rev-parse --verify --quiet "$H_S^2" 2>/dev/null)" ] && [ -n "$H_X" ]; then ok
else no "#3939 fixture: the pushed commit was meant to be the branch's merge of main, and the range to merge another branch (see $HV/build.log)"; fi
ans="$(cd "$HV/work" && env "HOME=$HOME" "PATH=$PATH_BASE" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$H_S" 2>&1)"
if [ -z "$ans" ]; then ok; else no "#3939 control: another branch cut from main merged, nothing set: there is nothing to set apart (got: $ans)"; fi
hist_three() {   # what git asked plainly in this folder says to each of the three questions
  local m
  git rev-list --merges -n 1 "$H_S..$H_C" 2>/dev/null
  m="$(git merge-base "$H_M" "$H_C" 2>/dev/null)"; printf '%s\n' "$m"
  git merge-base --is-ancestor "$m" "$H_S" 2>/dev/null; printf 'held %s\n' "$?"
}
HV_THREE="$(cd "$HV/work" && hist_three)"
s_h13() { g replace --graft "$H_S" "$(git rev-parse "$H_S^1")"; hist_three > ../three; }
u_h13() { git replace -d "$H_S"; }
history_case h13 "a replace ref that makes the pushed merge of main single parent" "$HV" s_h13 "a replace ref (git replace -l)" "$REPLACE_TODO" u_h13 ""
h13_three="$(cat "$TMPROOT/hist.h13/three" 2>/dev/null)"
if [ "${h13_three%held *}" = "${HV_THREE%held *}" ] && [ "${h13_three##*held }" = 1 ] && [ "${HV_THREE##*held }" = 0 ]; then ok
else no "#3939 h13 fixture: the replace ref was meant to change only whether the pushed commit held main's commit (before: $HV_THREE; with it: ${h13_three:-nothing})"; fi
case "$HIST_ANS" in
  *"Asked here, git says this push merges "*" at commit "*) ok ;;
  *) no "#3939 h13: the refusal says the checkout reads the push as merging main (got: ${HIST_ANS:-nothing})" ;;
esac
# Where git cannot be asked alone and the checkout sees no merge in the range, there is nothing to
# set apart: the range is no merge judged whole, and no default branch is said to be missing.
hist_ids "$HN"
ans="$(cd "$HN/work" && env "HOME=$HOME" "PATH=$PATH_BASE" "TMPDIR=$TMPROOT/nowhere" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$H_S" 2>&1)"
if [ ! -e "$TMPROOT/nowhere" ] && [ -z "$ans" ]; then ok
else no "#3939 a push that never merged main, TMPDIR naming no folder: there is nothing to set apart and nothing judged whole (got: $ans)"; fi
# A commit graph file also records each commit's parents, and git asked in the checkout reads it,
# with no graft, replace ref or shallow file. Here it makes the branch's merge of main single
# parent, so the checkout sees no merge where git asked alone sets main apart: the push is
# refused. The refusal names no setting, because none of those it looks for is there. The merge is
# below HEAD because git reads the commit a range ends at from its object, not from the graph.
CGEDIT="$TMPROOT/cg-edit.py"
cat > "$CGEDIT" <<'PY'
import hashlib, os, struct, sys
path, child = sys.argv[1], sys.argv[2]
data = bytearray(open(path, "rb").read())
assert data[:4] == b"CGPH", "not a commit graph"
chunks = {}
for i in range(data[6] + 1):
    off = 8 + i * 12
    chunks[bytes(data[off:off + 4])] = struct.unpack(">Q", data[off + 4:off + 12])[0]
oidf, oidl, cdat = chunks[b"OIDF"], chunks[b"OIDL"], chunks[b"CDAT"]
n = struct.unpack(">I", data[oidf + 255 * 4:oidf + 256 * 4])[0]
oids = [bytes(data[oidl + i * 20:oidl + (i + 1) * 20]).hex() for i in range(n)]
entry = cdat + oids.index(child) * 36
data[entry + 24:entry + 28] = struct.pack(">I", 0x70000000)
body = bytes(data[:-20])
os.chmod(path, 0o644)
open(path, "wb").write(body + hashlib.sha1(body).digest())
PY
s_h14() { g commit-graph write --reachable && python3 -I "$CGEDIT" .git/objects/info/commit-graph "$H_X"; }
history_case h14 "a commit graph file that makes the merge of main the branch made single parent" "$HO" s_h14 "Which setting it is could not be told from here" "To look:" "" ""
rm -f "$TMPROOT/hist.h14/work/.git/objects/info/commit-graph"
hist_ids "$HO"
ans="$(cd "$TMPROOT/hist.h14/work" && env "HOME=$HOME" "PATH=$PATH_BASE" bash -c '. "$1" && ps_merged_apart "$2"' _ "$LIB" "$H_S" 2>/dev/null)"
if [ "$ans" = "apart ${HO_OUT%%$'\n'*} $HO_M1" ]; then ok
else no "#3939 h14: with the commit graph file removed, the answer is the one git gives with nothing set (wanted: apart ${HO_OUT%%$'\n'*} $HO_M1; got: ${ans:-nothing})"; fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
