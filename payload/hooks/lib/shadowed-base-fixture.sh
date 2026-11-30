#!/usr/bin/env bash
#
# shadowed-base-fixture.sh: the states a push gate's suite puts a repository in to show that the
# gate still reads what the branch adds when the base of the push is not what it looks like
# (claude-config#3906): a short reference name that no longer means the remote tracking reference
# it was written for, or no base that can be placed on the remote at all.
#
# Sourced by test suites only. No hook uses it.
#
# git resolves a short name such as origin/main to a tag of that name first, then a local branch,
# and only then the remote tracking reference. Each push gate's suite proves the same shapes, so
# they are made here once, on a repository the suite built (lib/merged-main-fixture.sh, or its own):
#
#   sbf_apply <work> <shape> : first commits one clean file on top, so the line under test is never
#                              in the newest commit (a gate that falls back to the newest commit
#                              alone must not read it there), then makes the shape:
#     control          nothing more: what the gate answers with no name in the way
#     master-branch    the remote's default branch is master, and a local branch origin/master
#     default-branch   a local branch named like the remote's default branch reference
#     default-tag      a tag of that name
#     upstream-branch  a local branch named like the remote tracking branch of the checked out branch
#     upstream-loose   the same, with core.warnAmbiguousRefs off, where git abbreviates the upstream
#                      to the short name the local branch answers to
#     no-remote-names  no upstream and no remote tracking reference at all; the local main is on HEAD
#     no-base          the same, with no local main or master either
#     local-upstream   the upstream is a local branch on HEAD; the remote tracking references stay
#   Every new name sits on HEAD. Returns 0 only when the shape holds (sbf_holds), so a suite that
#   asserts it never passes a row on a repository where nothing was in the way (L1).
#
#   sbf_holds <work> <shape> : 0 when the shape is in place. For a named shape, the short name
#                              resolves to HEAD while the reference named in full still holds an
#                              older commit. Always 0 for control.
#
#   SBF_NAMED  : control and the shapes that put a name in the way, for a suite that asserts names.
#   SBF_SHAPES : every shape, control first, for a suite to loop over.
#
# Two more states, where reading the push from further back, or finding the default branch another
# way, would judge LESS than reading it by the short names did. A gate must refuse in each:
#
#   sbf_held_repo <root> <path> <content> : builds <root>/origin.git and <root>/work and prints
#                              <root>/work. main holds <path> with <content>, the line under test,
#                              and is pushed; branch feat is cut from it and pushed, so the remote
#                              already holds the line on both.
#   sbf_put_back <work> <path> <state> : one commit empties <path> and the next puts its content
#                              back, so the newest commit alone adds the line and the range from the
#                              remote does not. Then makes the state (SBF_PUT_BACK):
#     control            nothing more: the upstream is the remote's, and the line is not the push's
#     upstream-on-head   the upstream is a local branch on HEAD
#     upstream-one-back  the upstream is a local branch on the commit that emptied the file
#     no-default         no upstream, the remote's branches are develop and feat, a local main on HEAD
#   Returns 0 only when the state holds and the two readings differ as described.
#
#   sbf_default_lost <work> <state> : refs/remotes/origin/HEAD is made a name no default branch can
#                              be read from (SBF_DEFAULT_LOST), origin/main left as it was:
#     gone        it points at a reference that does not exist
#     elsewhere   it points at another remote's branch, on the repository's first commit
#   Returns 0 only when origin/HEAD reads so and the remote's main (or master) still names a commit.

SBF_NAMED="control master-branch default-branch default-tag upstream-branch upstream-loose"
SBF_SHAPES="$SBF_NAMED no-remote-names no-base local-upstream"
SBF_PUT_BACK="control upstream-on-head upstream-one-back no-default"
SBF_DEFAULT_LOST="gone elsewhere"

sbf__git() {  # <work> <git args...>
  local w="$1"; shift
  git -C "$w" -c user.name=t -c user.email=t@t.t -c commit.gpgsign=false "$@"
}

# The remote's default branch as the repository at $1 knows it: main, or master where only that is there.
sbf__default() {  # <work>
  if git -C "$1" rev-parse --verify --quiet refs/remotes/origin/main >/dev/null 2>&1; then printf main
  else printf master; fi
}

# The short name the shape puts in the way, and the reference in full it must not answer for.
sbf__names() {  # <work> <shape>  ->  SBF_SHORT, SBF_FULL
  local cur
  case "$2" in
    master-branch|default-branch|default-tag) SBF_SHORT="origin/$(sbf__default "$1")" ;;
    upstream-branch|upstream-loose)
      cur="$(git -C "$1" symbolic-ref --quiet --short HEAD 2>/dev/null)"
      SBF_SHORT="origin/$cur" ;;
    *) SBF_SHORT=""; SBF_FULL=""; return 0 ;;
  esac
  SBF_FULL="refs/remotes/$SBF_SHORT"
}

sbf_apply() {  # <work> <shape>
  local w="$1" shape="$2" cur r
  {
    mkdir -p "$w/notes"
    printf 'A later note.\n' > "$w/notes/later.txt"
    sbf__git "$w" add notes/later.txt
    sbf__git "$w" commit -qm "a later clean commit"
    if [ "$shape" = master-branch ] && [ "$(sbf__default "$w")" = main ]; then
      git -C "$(git -C "$w" remote get-url origin)" branch -m main master
      sbf__git "$w" update-ref refs/remotes/origin/master refs/remotes/origin/main
      sbf__git "$w" update-ref -d refs/remotes/origin/main
      if git -C "$w" symbolic-ref --quiet refs/remotes/origin/HEAD; then
        sbf__git "$w" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/master
      fi
    fi
    sbf__names "$w" "$shape"
    cur="$(git -C "$w" symbolic-ref --quiet --short HEAD 2>/dev/null)"
    case "$shape" in
      control) ;;
      default-tag) sbf__git "$w" tag "$SBF_SHORT" HEAD ;;
      upstream-loose)
        sbf__git "$w" branch "$SBF_SHORT" HEAD
        sbf__git "$w" config core.warnAmbiguousRefs false ;;
      master-branch|default-branch|upstream-branch) sbf__git "$w" branch "$SBF_SHORT" HEAD ;;
      no-remote-names|no-base)
        sbf__git "$w" branch --unset-upstream
        sbf__git "$w" symbolic-ref -d refs/remotes/origin/HEAD
        for r in $(git -C "$w" for-each-ref --format='%(refname)' refs/remotes); do
          sbf__git "$w" update-ref -d "$r"
        done
        for r in main master; do
          [ "$r" = "$cur" ] && continue
          if [ "$shape" = no-base ]; then sbf__git "$w" branch -D "$r"
          elif [ "$r" = main ]; then sbf__git "$w" branch -f main HEAD; fi
        done ;;
      local-upstream)
        sbf__git "$w" branch -f sbf-local HEAD
        sbf__git "$w" branch --set-upstream-to=sbf-local ;;
      *) return 1 ;;
    esac
  } >/dev/null 2>&1
  sbf_holds "$w" "$shape"
}

sbf_holds() {  # <work> <shape>
  local head short full cur r
  head="$(git -C "$1" rev-parse --verify --quiet HEAD 2>/dev/null)" || return 1
  cur="$(git -C "$1" symbolic-ref --quiet --short HEAD 2>/dev/null)"
  case "$2" in
    control) return 0 ;;
    no-remote-names|no-base)
      [ -z "$(git -C "$1" for-each-ref --format='%(refname)' refs/remotes 2>/dev/null)" ] || return 1
      git -C "$1" rev-parse --verify --quiet '@{u}' >/dev/null 2>&1 && return 1
      if [ "$2" = no-base ]; then
        for r in main master; do
          [ "$r" = "$cur" ] && continue
          git -C "$1" rev-parse --verify --quiet "refs/heads/$r" >/dev/null 2>&1 && return 1
        done
        return 0
      fi
      [ "$cur" = main ] || [ "$(git -C "$1" rev-parse --verify --quiet refs/heads/main 2>/dev/null)" = "$head" ]
      return ;;
    local-upstream)
      [ "$(git -C "$1" rev-parse --symbolic-full-name '@{u}' 2>/dev/null)" = refs/heads/sbf-local ] || return 1
      [ "$(git -C "$1" rev-parse --verify --quiet refs/heads/sbf-local 2>/dev/null)" = "$head" ]
      return ;;
  esac
  sbf__names "$1" "$2"
  [ -n "$SBF_SHORT" ] || return 1
  short="$(git -C "$1" rev-parse --verify --quiet "$SBF_SHORT" 2>/dev/null)" || return 1
  full="$(git -C "$1" rev-parse --verify --quiet "$SBF_FULL" 2>/dev/null)" || return 1
  [ "$short" = "$head" ] && [ "$full" != "$head" ]
}

sbf_held_repo() {  # <root> <path> <content>
  local root="$1" path="$2" w="$1/work"
  {
    mkdir -p "$root"
    git init -q --bare "$root/origin.git"
    git init -q -b main "$w"
    case "$path" in */*) mkdir -p "$w/${path%/*}" ;; esac
    printf 'baseline\n' > "$w/README.md"
    printf '%s' "$3" > "$w/$path"
    sbf__git "$w" add README.md "$path"
    sbf__git "$w" commit -qm init
    sbf__git "$w" remote add origin "$root/origin.git"
    sbf__git "$w" push -qu origin main
    sbf__git "$w" checkout -qb feat
    mkdir -p "$w/notes"
    printf 'Feature notes.\n' > "$w/notes/feat.txt"
    sbf__git "$w" add notes/feat.txt
    sbf__git "$w" commit -qm feat
    sbf__git "$w" push -qu origin feat
  } >/dev/null 2>&1
  printf '%s' "$w"
}

sbf_put_back() {  # <work> <path> <state>
  local w="$1" path="$2" state="$3" held head up
  held="$(cat "$w/$path" 2>/dev/null)" || return 1
  [ -n "$held" ] || return 1
  {
    : > "$w/$path"
    sbf__git "$w" add "$path"
    sbf__git "$w" commit -qm "take the line out"
    printf '%s\n' "$held" > "$w/$path"
    sbf__git "$w" add "$path"
    sbf__git "$w" commit -qm "put the line back"
    case "$state" in
      control) ;;
      upstream-on-head)
        sbf__git "$w" branch -f sbf-local HEAD
        sbf__git "$w" branch --set-upstream-to=sbf-local ;;
      upstream-one-back)
        sbf__git "$w" branch -f sbf-local HEAD~1
        sbf__git "$w" branch --set-upstream-to=sbf-local ;;
      no-default)
        sbf__git "$w" branch --unset-upstream
        sbf__git "$w" update-ref refs/remotes/origin/develop refs/remotes/origin/main
        sbf__git "$w" update-ref -d refs/remotes/origin/main
        sbf__git "$w" symbolic-ref -d refs/remotes/origin/HEAD
        sbf__git "$w" branch -f main HEAD ;;
      *) return 1 ;;
    esac
  } >/dev/null 2>&1
  head="$(git -C "$w" rev-parse --verify --quiet HEAD 2>/dev/null)" || return 1
  # The remote holds the file as HEAD has it, and the newest commit alone changes it.
  git -C "$w" diff --quiet refs/remotes/origin/feat HEAD -- "$path" 2>/dev/null || return 1
  git -C "$w" diff --quiet HEAD~1 HEAD -- "$path" 2>/dev/null && return 1
  up="$(git -C "$w" rev-parse --symbolic-full-name '@{u}' 2>/dev/null)"
  case "$state" in
    control) [ "$up" = refs/remotes/origin/feat ] ;;
    upstream-on-head)
      [ "$up" = refs/heads/sbf-local ] && [ "$(git -C "$w" rev-parse --verify --quiet refs/heads/sbf-local 2>/dev/null)" = "$head" ] ;;
    upstream-one-back)
      [ "$up" = refs/heads/sbf-local ] && [ "$(git -C "$w" rev-parse --verify --quiet refs/heads/sbf-local 2>/dev/null)" = "$(git -C "$w" rev-parse --verify --quiet HEAD~1 2>/dev/null)" ] ;;
    no-default)
      case "$up" in refs/?*) return 1 ;; esac
      git -C "$w" rev-parse --verify --quiet refs/remotes/origin/main >/dev/null 2>&1 && return 1
      git -C "$w" symbolic-ref --quiet refs/remotes/origin/HEAD >/dev/null 2>&1 && return 1
      git -C "$w" rev-parse --verify --quiet refs/remotes/origin/develop >/dev/null 2>&1 || return 1
      [ "$(git -C "$w" rev-parse --verify --quiet refs/heads/main 2>/dev/null)" = "$head" ] ;;
  esac
}

sbf_default_lost() {  # <work> <state>
  local w="$1" state="$2" first target
  {
    case "$state" in
      gone) sbf__git "$w" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/gone ;;
      elsewhere)
        first="$(git -C "$w" rev-list --max-parents=0 HEAD | tail -n 1)"
        sbf__git "$w" update-ref refs/remotes/fork/main "$first"
        sbf__git "$w" symbolic-ref refs/remotes/origin/HEAD refs/remotes/fork/main ;;
      *) return 1 ;;
    esac
  } >/dev/null 2>&1
  git -C "$w" rev-parse --verify --quiet "refs/remotes/origin/$(sbf__default "$w")^{commit}" >/dev/null 2>&1 || return 1
  target="$(git -C "$w" symbolic-ref --quiet refs/remotes/origin/HEAD 2>/dev/null)"
  case "$state" in
    gone) [ "$target" = refs/remotes/origin/gone ] && ! git -C "$w" rev-parse --verify --quiet "$target" >/dev/null 2>&1 ;;
    elsewhere) [ "$target" = refs/remotes/fork/main ] && git -C "$w" rev-parse --verify --quiet "$target^{commit}" >/dev/null 2>&1 ;;
  esac
}
