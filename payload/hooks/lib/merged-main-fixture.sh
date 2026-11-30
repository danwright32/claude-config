#!/usr/bin/env bash
#
# merged-main-fixture.sh: the repository a push gate's suite builds to show that a branch answers
# only for its own lines after it merges main in (claude-config#3015).
#
# Sourced by test suites only. No hook uses it.
#
# Every push gate that reads the committed range from the upstream's merge base used to blame a
# branch for whatever main gained since the branch was last pushed, once the branch merged main in.
# Each gate's suite proves its own fix in the same shape, so the shape is built here once rather
# than once per suite, where five copies would drift into five different fixtures (L613):
#
#   mmf_repo <root> <mode> <main path> <main content> [<conflict path> <resolution extra>
#            [<line 3 at first> [<one more first file> <its content>]]]
#
# builds <root>/origin.git and <root>/work, and prints <root>/work:
#   1. main holds README.md and <conflict path> ("shared line"), pushed to origin;
#   2. branch feat adds notes/feat.txt and is pushed, so it tracks origin/feat;
#   3. main gains <main path> holding <main content> (the offending line), pushed;
#   4. feat merges origin/main. In mode conflict, each side first edits <conflict path>, and the
#      resolution keeps the branch's line and adds <resolution extra> after it, the line that is
#      still the branch's own and must still be judged. Mode pending builds the same conflict and
#      stages the same resolution but never commits it, so the merge is still in progress
#      (MERGE_HEAD names it), as it is when one command concludes it and pushes,
#      `git commit --no-edit && git push` (claude-config#3062).
#      Mode both makes a merge git settles by itself in a file BOTH sides changed, which is where
#      a merge driver is asked (claude-config#3908): <conflict path> starts as nine lines, the
#      pushed feat commit edits its line 1, main edits its line 9, and a feat commit that is NOT
#      pushed puts <resolution extra> in place of its line 3, the line that is the branch's own and
#      must be judged. The merge of main is then clean. <line 3 at first> is what that line held
#      until then ("shared line 3" when not given), and <one more first file> is committed with
#      the first commit, for a gate whose finding is something the own line took away, a reference
#      to that file. A tenth argument is line 9 as main has it, for a case whose finding is a line
#      of main's own in the file both sides changed.
# <conflict path> defaults to src/shared.ts. Contents are written with printf '%s', so a caller
# that wants a trailing newline puts one in.
#
#   mmf_pushed_file_driver <work> <path>
#
# sets, in <work>'s own git settings and .git/info/attributes, a merge driver that answers every
# merge of <path> with the file as HEAD holds it. The merge a push gate makes to set main apart
# then gives back a tree already holding whatever the branch did to <path>, so the branch's own
# line is in no diff the gate reads (claude-config#3908).
#
#   mmf_built <work> <main path> : 0 when the fixture holds what the cases rest on: the branch
#                                  tracks origin/feat, main's file is in its tree, and exactly one
#                                  merge sits between the upstream and HEAD. Each suite asserts it,
#                                  because a fixture that silently failed to merge would make every
#                                  "the push is allowed" case pass for the wrong reason (L1).

mmf__git() {  # <work> <git args...>
  local w="$1"; shift
  git -C "$w" -c user.name=t -c user.email=t@t.t -c commit.gpgsign=false "$@"
}

mmf__write() {  # <file> <content>
  case "$1" in */*) mkdir -p "${1%/*}" ;; esac
  printf '%s' "$2" > "$1"
}

# The nine lines of the shared file in mode both: line 1 as the branch has it when $1 is set,
# line 3 as $2, line 9 as main has it when $3 is set.
mmf__nine() {  # <branch?> <line 3> <line 9 as main has it, or empty>
  local i line
  for i in 1 2 3 4 5 6 7 8 9; do
    line="shared line $i"
    [ "$i" = 1 ] && [ -n "$1" ] && line="shared line 1, as the branch has it"
    [ "$i" = 3 ] && line="$2"
    [ "$i" = 9 ] && [ -n "$3" ] && line="$3"
    printf '%s\n' "$line"
  done
}
MMF_MAIN_NINE="shared line 9, as main has it"

mmf_pushed_file_driver() {  # <work> <path>
  mmf__driver "$1" "$2" pushedfile "git show HEAD:$2 > %A"
}

#   mmf_driver_answers <work> <path> : 0 when git, asked plainly in <work> for the merge of the
#                                      pushed commit with main, now gives back <path> as HEAD holds
#                                      it. Each suite asserts it after setting the driver, because
#                                      a driver that never ran would leave its case passing for
#                                      the wrong reason (L1).
mmf_driver_answers() {  # <work> <path>
  local out tree def
  def="$(mmf__default "$1")" || return 1
  out="$(git -C "$1" merge-tree --write-tree --no-messages '@{u}' "$def" 2>/dev/null)"
  tree="${out%%$'\n'*}"
  [ -n "$tree" ] || return 1
  [ "$(git -C "$1" rev-parse --verify --quiet "$tree:$2" 2>/dev/null)" = "$(git -C "$1" rev-parse --verify --quiet "HEAD:$2" 2>/dev/null)" ]
}

#   mmf_dropping_driver <work> <path> <words>
#
# sets a merge driver for <path> that merges as git does and then drops every line holding
# <words>. The merge git works out in <work> then lacks a line both sides hold, so a gate reading
# that merge blames the branch for a line it never wrote, and a gate that never asks the checkout
# does not see what the other refuses (claude-config#3939).
#
#   mmf_failing_driver <work> <path> : sets one that fails, so the checkout's merge keeps the
#                                      pushed commit's file and main's own lines there read as added.
#   mmf_checkout_merge_file <work> <path> : prints <path> as git, asked plainly in <work> for the
#                                      merge of the pushed commit with main, gives it back. Each
#                                      suite reads it after setting a driver (L1).
mmf__driver() {  # <work> <path> <name> <command>
  local info
  git -C "$1" config "merge.$3.driver" "$4" || return 1
  info="$(git -C "$1" rev-parse --path-format=absolute --git-path info 2>/dev/null)" || return 1
  mkdir -p "$info" || return 1
  printf '%s merge=%s\n' "$2" "$3" >> "$info/attributes"
}

mmf_dropping_driver() {  # <work> <path> <words>
  mmf__driver "$1" "$2" dropping "git merge-file %A %O %B; grep -v '$3' %A > %A.kept; mv %A.kept %A"
}

mmf_failing_driver() {  # <work> <path>
  mmf__driver "$1" "$2" failing "false"
}

mmf_checkout_merge_file() {  # <work> <path>
  local out tree def
  def="$(mmf__default "$1")" || return 1
  out="$(git -C "$1" merge-tree --write-tree --no-messages '@{u}' "$def" 2>/dev/null)"
  tree="${out%%$'\n'*}"
  [ -n "$tree" ] || return 1
  git -C "$1" show "$tree:$2" 2>/dev/null
}

#   mmf_index_hook <work> [<hooks folder>]
#
# gives <work> a post-index-change hook, a program git runs each time it writes an index, the one
# GIT_INDEX_FILE names included. This one reads HEAD's tree into that index. A tree a gate builds
# through an index of its own, with git asked in the checkout, then comes out as HEAD's, and the
# diff from it is empty: the branch's own line is in nothing the gate reads. With <hooks folder>
# the hook is put there and core.hooksPath names the folder. Each run adds a line to a file in
# <work>'s git folder, which mmf_index_hook_runs counts.
#
#   mmf_index_watcher <work> : names a program in core.fsmonitor, which git runs when it reads an
#                              index in the checkout. It changes nothing and is counted the same way.
#   mmf_index_hook_answers <work> [<the pushed commit>] :
#                                   0 when git, asked plainly in <work> to read the pushed commit
#                                   (the upstream's, when none is given) into an index of its own,
#                                   now writes HEAD's tree from it. Each suite asserts it after
#                                   setting the hook (L1).
#   mmf_index_hook_runs <work> : prints how many times either program has run.
#   mmf_index_hook_forget <work> : starts that count again from nothing.
mmf__ran_file() {  # <work>
  local gd
  gd="$(git -C "$1" rev-parse --path-format=absolute --git-dir 2>/dev/null)" || return 1
  printf '%s/mmf-local-program.ran' "$gd"
}

mmf_index_hook() {  # <work> [<hooks folder>]
  local w="$1" dir="${2:-}" ran
  ran="$(mmf__ran_file "$w")" || return 1
  if [ -n "$dir" ]; then git -C "$w" config core.hooksPath "$dir" || return 1; else dir="${ran%/*}/hooks"; fi
  mkdir -p "$dir" || return 1
  printf '%s\n' '#!/bin/sh' "printf 'hook\\n' >> '$ran'" '[ -n "${MMF_INDEX_HOOK:-}" ] && exit 0' \
    'MMF_INDEX_HOOK=1 git read-tree HEAD' > "$dir/post-index-change" || return 1
  chmod +x "$dir/post-index-change"
}

mmf_index_watcher() {  # <work>
  local ran
  ran="$(mmf__ran_file "$1")" || return 1
  printf '%s\n' '#!/bin/sh' "printf 'watcher\\n' >> '$ran'" > "${ran%/*}/mmf-watcher" || return 1
  chmod +x "${ran%/*}/mmf-watcher" && git -C "$1" config core.fsmonitor "${ran%/*}/mmf-watcher"
}

mmf_index_hook_answers() {  # <work> [<the pushed commit>]
  local ran idx t from="${2:-}"
  [ -n "$from" ] || from='@{u}'
  ran="$(mmf__ran_file "$1")" || return 1
  idx="${ran%/*}/mmf-probe-index"
  t="$(cd "$1" && GIT_INDEX_FILE="$idx" git read-tree "$from" 2>/dev/null && GIT_INDEX_FILE="$idx" git write-tree 2>/dev/null)"
  rm -f "$idx" "$idx.lock"
  [ -n "$t" ] || return 1
  [ "$t" = "$(git -C "$1" rev-parse --verify --quiet 'HEAD^{tree}' 2>/dev/null)" ] || return 1
  [ "$t" != "$(git -C "$1" rev-parse --verify --quiet "$from^{tree}" 2>/dev/null)" ]
}

mmf_index_hook_runs() {  # <work>
  local ran
  ran="$(mmf__ran_file "$1")" || return 1
  if [ -f "$ran" ]; then awk 'END { print NR }' "$ran"; else printf '0\n'; fi
}

mmf_index_hook_forget() {  # <work>
  local ran
  ran="$(mmf__ran_file "$1")" || return 1
  rm -f "$ran"
}

#   mmf_unasked_bin <state> <folder>
#
# makes <folder>/<state> hold a stand in that puts a gate in one of the states where git cannot be
# asked alone for the merge of main (claude-config#3939), and prints that folder, for a suite to
# put first on the PATH of the gate's process. MMF_UNASKED_STATES lists the states:
#   notmp       mktemp fails for the throwaway folder git is asked alone in, and for nothing else
#   alonefail   git fails at every call made in that folder
#   nomt-alone  git merge-tree fails in that folder and answers in the checkout
#   nomt-all    git has no merge-tree anywhere, as before git 2.38
# A fifth state is no stand in but a repository: one whose objects are SHA-256, which a suite
# builds with GIT_DEFAULT_HASH=sha256 set while its fixture is made.
MMF_UNASKED_STATES="notmp alonefail nomt-alone nomt-all"
mmf_unasked_bin() {  # <state> <folder>
  local dir="$2/$1" real_git real_mktemp
  real_git="$(command -v git 2>/dev/null)" || return 1
  real_mktemp="$(command -v mktemp 2>/dev/null)" || return 1
  mkdir -p "$dir" || return 1
  case "$1" in
    notmp)
      printf '#!/bin/sh\ncase "$*" in *ps-merge.*) exit 1 ;; esac\nexec "%s" "$@"\n' "$real_mktemp" > "$dir/mktemp" && chmod +x "$dir/mktemp" || return 1 ;;
    alonefail)
      printf '#!/bin/sh\ncase "${GIT_DIR:-}" in */ps-merge.*) exit 128 ;; esac\nexec "%s" "$@"\n' "$real_git" > "$dir/git" && chmod +x "$dir/git" || return 1 ;;
    nomt-alone)
      printf '#!/bin/sh\ncase "${GIT_DIR:-}" in */ps-merge.*) for a in "$@"; do [ "$a" = merge-tree ] && exit 128; done ;; esac\nexec "%s" "$@"\n' "$real_git" > "$dir/git" && chmod +x "$dir/git" || return 1 ;;
    nomt-all)
      printf '#!/bin/sh\nfor a in "$@"; do [ "$a" = merge-tree ] && { echo "git: merge-tree is not a git command" >&2; exit 1; }; done\nexec "%s" "$@"\n' "$real_git" > "$dir/git" && chmod +x "$dir/git" || return 1 ;;
    *) return 1 ;;
  esac
  printf '%s' "$dir"
}

#   mmf_unasked_words <state> : words only that state's refusal holds, for a suite to look for.
#                               sha256 is a state here too.
mmf_unasked_words() {  # <state>
  case "$1" in
    notmp) printf '%s' "a folder to ask git in could not be made" ;;
    alonefail|sha256) printf '%s' "git could not list the commits being pushed" ;;
    nomt-alone|nomt-all) printf '%s' "git merge-tree could not work out the merge" ;;
    *) return 1 ;;
  esac
}

# The remote tracking ref of the default branch in <work>, whatever a suite's repository named it.
mmf__default() {  # <work>
  local c
  for c in origin/HEAD origin/main origin/master; do
    if git -C "$1" rev-parse --verify --quiet "$c^{commit}" >/dev/null 2>&1; then printf '%s' "$c"; return 0; fi
  done
  return 1
}

#   mmf_both_in <work> <path> <own line> [<test path>]
#
# makes the mode both history inside a repository a suite already built, for a gate whose suite
# needs its own (a stand in for the judge, a remote with a particular address): <work> has an
# origin it can push to and stands on its default branch, already pushed. <path> is committed
# there as nine lines; branch feature edits its line 1, adds <test path> when one is given, and
# is pushed; the default branch edits its line 9; a feature commit that is NOT pushed puts
# <own line> in place of line 3; and feature merges the default branch, cleanly.
#
#   mmf_both_built <work> <path> <own line> : 0 when that is what <work> holds.
mmf_both_in() {  # <work> <path> <own line> [<test path>]
  local w="$1" path="$2" own="$3" test_path="${4:-}" main
  {
    main="$(git -C "$w" symbolic-ref --quiet --short HEAD)" || return 1
    mmf__git "$w" remote set-head origin "$main"
    mmf__write "$w/$path" "$(mmf__nine "" "shared line 3" "")"$'\n'
    mmf__git "$w" add "$path"
    mmf__git "$w" commit -qm "the shared file"
    mmf__git "$w" push -q origin "$main"
    mmf__git "$w" checkout -qb feature
    mmf__write "$w/$path" "$(mmf__nine branch "shared line 3" "")"$'\n'
    mmf__git "$w" add "$path"
    if [ -n "$test_path" ]; then
      mmf__write "$w/$test_path" $'test("shared", () => { expect(1).toBe(1); });\n'
      mmf__git "$w" add "$test_path"
    fi
    mmf__git "$w" commit -qm "feature edits line 1"
    mmf__git "$w" push -qu origin feature
    mmf__git "$w" checkout -q "$main"
    mmf__write "$w/$path" "$(mmf__nine "" "shared line 3" "$MMF_MAIN_NINE")"$'\n'
    mmf__git "$w" add "$path"
    mmf__git "$w" commit -qm "the default branch edits line 9"
    mmf__git "$w" push -q origin "$main"
    mmf__git "$w" checkout -q feature
    mmf__write "$w/$path" "$(mmf__nine branch "$own" "")"$'\n'
    mmf__git "$w" add "$path"
    mmf__git "$w" commit -qm "feature edits line 3, not pushed"
    mmf__git "$w" merge -q --no-edit "origin/$main"
  } >/dev/null 2>&1
}

mmf_both_built() {  # <work> <path> <own line>
  [ "$(git -C "$1" rev-parse --abbrev-ref '@{u}' 2>/dev/null)" = origin/feature ] || return 1
  [ "$(git -C "$1" rev-list --merges --count '@{u}..HEAD' 2>/dev/null)" = 1 ] || return 1
  git -C "$1" diff --quiet HEAD 2>/dev/null || return 1
  [ "$(sed -n 3p "$1/$2" 2>/dev/null)" = "$3" ] || return 1
  [ "$(sed -n 1p "$1/$2" 2>/dev/null)" = "shared line 1, as the branch has it" ] || return 1
  [ "$(sed -n 9p "$1/$2" 2>/dev/null)" = "$MMF_MAIN_NINE" ]
}

mmf_repo() {
  local root="$1" mode="$2" main_path="$3" main_content="$4"
  local conflict_path="${5:-src/shared.ts}" extra="${6:-}" w
  local first3="${7:-shared line 3}" also_path="${8:-}" also_content="${9:-}" main9="${10:-$MMF_MAIN_NINE}"
  w="$root/work"
  # In mode both the own line is one line of nine, so a newline a caller ended it with is dropped.
  [ "$mode" = both ] && extra="${extra%$'\n'}"
  mkdir -p "$root"
  git init -q --bare "$root/origin.git" >/dev/null 2>&1
  git init -q -b main "$w" >/dev/null 2>&1
  {
    mmf__write "$w/README.md" $'baseline\n'
    if [ "$mode" = both ]; then
      mmf__write "$w/$conflict_path" "$(mmf__nine "" "$first3" "")"$'\n'
      if [ -n "$also_path" ]; then
        mmf__write "$w/$also_path" "$also_content"
        mmf__git "$w" add "$also_path"
      fi
    else
      mmf__write "$w/$conflict_path" $'shared line\n'
    fi
    mmf__git "$w" add README.md "$conflict_path"
    mmf__git "$w" commit -qm init
    mmf__git "$w" remote add origin "$root/origin.git"
    mmf__git "$w" push -qu origin main

    mmf__git "$w" checkout -qb feat
    mmf__write "$w/notes/feat.txt" $'Feature notes.\n'
    mmf__git "$w" add notes/feat.txt
    if [ "$mode" = both ]; then
      mmf__write "$w/$conflict_path" "$(mmf__nine branch "$first3" "")"$'\n'
      mmf__git "$w" add "$conflict_path"
    fi
    mmf__git "$w" commit -qm feat
    mmf__git "$w" push -qu origin feat
    if [ "$mode" = both ]; then
      mmf__write "$w/$conflict_path" "$(mmf__nine branch "$extra" "")"$'\n'
      mmf__git "$w" add "$conflict_path"
      mmf__git "$w" commit -qm "feat edits the shared file, not pushed"
    fi
    if [ "$mode" = conflict ] || [ "$mode" = pending ]; then
      mmf__write "$w/$conflict_path" $'shared line, as the branch has it\n'
      mmf__git "$w" add "$conflict_path"
      mmf__git "$w" commit -qm "feat edits the shared file"
    fi

    mmf__git "$w" checkout -q main
    mmf__write "$w/$main_path" "$main_content"
    mmf__git "$w" add "$main_path"
    if [ "$mode" = conflict ] || [ "$mode" = pending ]; then
      mmf__write "$w/$conflict_path" $'shared line, as main has it\n'
      mmf__git "$w" add "$conflict_path"
    fi
    if [ "$mode" = both ]; then
      mmf__write "$w/$conflict_path" "$(mmf__nine "" "$first3" "$main9")"$'\n'
      mmf__git "$w" add "$conflict_path"
    fi
    mmf__git "$w" commit -qm "main gains a file"
    mmf__git "$w" push -q origin main

    mmf__git "$w" checkout -q feat
    mmf__git "$w" merge -q --no-edit origin/main
    if [ "$mode" = conflict ] || [ "$mode" = pending ]; then
      mmf__write "$w/$conflict_path" "shared line, as the branch has it
$extra"
      mmf__git "$w" add "$conflict_path"
      [ "$mode" = pending ] || mmf__git "$w" commit -q --no-edit
    fi
  } >/dev/null 2>&1
  printf '%s' "$w"
}

mmf_built() {  # <work> <main path>
  [ -e "$1/$2" ] || return 1
  [ "$(git -C "$1" rev-parse --abbrev-ref '@{u}' 2>/dev/null)" = origin/feat ] || return 1
  [ "$(git -C "$1" rev-list --merges --count '@{u}..HEAD' 2>/dev/null)" = 1 ] || return 1
  git -C "$1" diff --quiet HEAD 2>/dev/null || return 1
}

#   mmf_pending <work> <main path> : 0 when a pending fixture holds what its cases rest on: the
#                                    branch tracks origin/feat, the merge of main is still in
#                                    progress (MERGE_HEAD names it), no merge commit sits between
#                                    the upstream and HEAD yet, nothing is left unmerged, and main's
#                                    file is staged for the commit that would conclude the merge.
#                                    Asserted for the same reason as mmf_built (L1).
mmf_pending() {  # <work> <main path>
  [ -e "$1/$2" ] || return 1
  [ "$(git -C "$1" rev-parse --abbrev-ref '@{u}' 2>/dev/null)" = origin/feat ] || return 1
  git -C "$1" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1 || return 1
  [ "$(git -C "$1" rev-list --merges --count '@{u}..HEAD' 2>/dev/null)" = 0 ] || return 1
  [ -z "$(git -C "$1" diff --name-only --diff-filter=U 2>/dev/null)" ] || return 1
  # Read into a variable first, never piped into a quiet grep, which can end the producer early and
  # fail the pipeline under pipefail on a fixture that is right (L183).
  local staged
  staged="$(git -C "$1" diff --cached --name-only 2>/dev/null)" || return 1
  case $'\n'"$staged"$'\n' in *$'\n'"$2"$'\n'*) return 0 ;; esac
  return 1
}
