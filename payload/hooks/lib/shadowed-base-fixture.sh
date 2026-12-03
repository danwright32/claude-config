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
# Further states, where reading the push from further back, or finding the default branch another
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
#
#   sbf_full_named <work> <kind> <name> : <name> is a reference named in full that no reference
#                              carries. git answers such a name with a reference of another name
#                              that ends in it, and this puts one on HEAD (SBF_FULL_NAMED):
#     branch       the local branch refs/heads/<name>, as git branch <name> makes it
#     tag          the tag refs/tags/<name>, as git tag <name> makes it
#     remote       refs/remotes/<name>, the branch of a remote called refs
#     remote-head  refs/remotes/<name>/HEAD
#     under-refs   refs/<name>
#   Returns 0 only when no reference is named <name> and git resolves <name> to HEAD.
#   SBF_FULL_NAMED_LOCAL are the kinds that put nothing under refs/remotes, for a repository that
#   holds no remote tracking reference: there the other two are one, on HEAD.
#
# The builders below each end with the upstream made a local branch on HEAD, so the reading by
# short names starts at the commit before HEAD and the reading by full names at what the remote
# holds. In each the newest commit alone is what a gate that read short names judged:
#
#   sbf_merged_put_back <work> <path> <lines> : on sbf_held_repo, main gains <lines> at the end of
#                              <path>, the branch merges main, one commit takes the lines out and
#                              the next puts them back. Read from the remote, the merge of main is
#                              set apart and the lines with it; the newest commit alone adds them.
#   sbf_no_added_line <work> <path> <kind> : on sbf_held_repo, two commits that leave <path> as the
#                              remote holds it, the newest adding no line of text to it
#                              (SBF_NO_ADDED_LINE):
#     line-deleted   the first adds a line and the newest takes it out
#     binary         <path> is made a binary file the remote holds, changed and changed back
#     mode           made executable and back
#     link           <path> is made a symbolic link the remote holds, moved and moved back (a diff
#                    prints where a link points as its one line, so that one is not checked)
#   sbf_put_back_between <work> <path> : on sbf_held_repo, one commit empties <path> and the next
#                              puts its line back between two new lines.
#   sbf_touched_twice <work> <path> : on sbf_held_repo, where <path> holds the line under test below
#                              a first line, one commit changes the first line and adds a line at
#                              the end, and the next changes the first line back. Neither reading
#                              shows the line under test as added: it is the remote's.
#   Each returns 0 only when the state holds as described.
#
#   sbf_setting <work> <setting> : one setting in the checkout's own git config that changes what
#                              git diff prints (SBF_SETTINGS). Returns 0 only when git reads it back.
#                              SBF_SETTINGS_LINES are those under which a diff still marks an added
#                              line with a plus sign under the usual a/ and b/ names, for a suite
#                              whose gate reads added lines; a gate that reads the list of files
#                              answers the same under every one.

SBF_NO_ADDED_LINE="line-deleted binary mode link"
SBF_SETTINGS_LINES="diff.interHunkContext=3 diff.algorithm=patience core.quotePath=false diff.renames=copies"
SBF_SETTINGS="$SBF_SETTINGS_LINES color.ui=always diff.noprefix=true diff.mnemonicPrefix=true diff.external=cat"
SBF_NAMED="control master-branch default-branch default-tag upstream-branch upstream-loose"
SBF_SHAPES="$SBF_NAMED no-remote-names no-base local-upstream"
SBF_PUT_BACK="control upstream-on-head upstream-one-back no-default"
SBF_DEFAULT_LOST="gone elsewhere"
SBF_FULL_NAMED_LOCAL="branch tag under-refs"
SBF_FULL_NAMED="$SBF_FULL_NAMED_LOCAL remote remote-head"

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

# The upstream made a local branch on HEAD, and whether it reads so.
sbf__local_upstream() {  # <work>
  sbf__git "$1" branch -f sbf-local HEAD >/dev/null 2>&1
  sbf__git "$1" branch --set-upstream-to=sbf-local >/dev/null 2>&1
  [ "$(git -C "$1" rev-parse --symbolic-full-name '@{u}' 2>/dev/null)" = refs/heads/sbf-local ] || return 1
  [ "$(git -C "$1" rev-parse --verify --quiet refs/heads/sbf-local 2>/dev/null)" = "$(git -C "$1" rev-parse --verify --quiet HEAD 2>/dev/null)" ]
}

# Does the newest commit of <work> add a line to <path>? Read with the settings a checkout may
# carry switched off, so the answer is about the commit and not about how this git prints it.
sbf__newest_adds() {  # <work> <path>
  local text line
  text="$(git -C "$1" -c color.ui=never -c diff.noprefix=false -c diff.mnemonicPrefix=false diff --no-ext-diff --no-textconv HEAD~1 HEAD -- "$2" 2>/dev/null)" || return 1
  while IFS= read -r line; do
    case "$line" in '+++'*) ;; '+'*) return 0 ;; esac
  done <<SBF_TEXT
$text
SBF_TEXT
  return 1
}

sbf_merged_put_back() {  # <work> <path> <main's lines>
  local w="$1" path="$2" lines="$3" up cur
  [ -s "$w/$path" ] || return 1
  cur="$(git -C "$w" symbolic-ref --quiet --short HEAD 2>/dev/null)"
  up="$(git -C "$w" rev-parse --symbolic-full-name '@{u}' 2>/dev/null)"
  case "$up" in refs/remotes/?*) ;; *) return 1 ;; esac
  {
    # Main gains the lines in a file the branch already has, and the branch merges main.
    sbf__git "$w" checkout -q main
    printf '%s' "$lines" >> "$w/$path"
    sbf__git "$w" add "$path"
    sbf__git "$w" commit -qm "main gains its lines"
    sbf__git "$w" push -q origin main
    sbf__git "$w" checkout -q "$cur"
    cp "$w/$path" "$w/$path.sbf-before"
    sbf__git "$w" merge -q --no-edit refs/remotes/origin/main
    mv "$w/$path.sbf-before" "$w/$path"
    sbf__git "$w" add "$path"
    sbf__git "$w" commit -qm "take main's lines out"
    printf '%s' "$lines" >> "$w/$path"
    sbf__git "$w" add "$path"
    sbf__git "$w" commit -qm "put main's lines back"
  } >/dev/null 2>&1
  # The merge is in what the remote's copy of the branch lacks, HEAD holds the file as main does,
  # and the newest commit alone adds main's lines.
  [ -n "$(git -C "$w" rev-list --merges -n 1 "$up..HEAD" 2>/dev/null)" ] || return 1
  git -C "$w" diff --quiet refs/remotes/origin/main HEAD -- "$path" 2>/dev/null || return 1
  sbf__newest_adds "$w" "$path" || return 1
  sbf__local_upstream "$w"
}

sbf_no_added_line() {  # <work> <path> <kind>
  local w="$1" path="$2" kind="$3"
  [ -f "$w/$path" ] || return 1
  {
    # A binary file or a link is first made what the remote holds.
    case "$kind" in
      binary) printf 'held\000one\n' > "$w/$path" ;;
      link) rm -f "$w/$path"; ln -s README.md "$w/$path" ;;
    esac
    case "$kind" in
      binary|link)
        sbf__git "$w" add "$path"
        sbf__git "$w" commit -qm "the remote holds this"
        sbf__git "$w" push -q origin HEAD ;;
    esac
    case "$kind" in
      line-deleted)
        cp "$w/$path" "$w/$path.sbf-held"
        printf 'one line more\n' >> "$w/$path" ;;
      binary) printf 'held\000two\n' > "$w/$path" ;;
      mode) chmod +x "$w/$path" ;;
      link) rm -f "$w/$path"; ln -s notes/feat.txt "$w/$path" ;;
      *) return 1 ;;
    esac
    sbf__git "$w" add "$path"
    sbf__git "$w" commit -qm "change it"
    case "$kind" in
      line-deleted) mv "$w/$path.sbf-held" "$w/$path" ;;
      binary) printf 'held\000one\n' > "$w/$path" ;;
      mode) chmod -x "$w/$path" ;;
      link) rm -f "$w/$path"; ln -s README.md "$w/$path" ;;
    esac
    sbf__git "$w" add "$path"
    sbf__git "$w" commit -qm "change it back"
  } >/dev/null 2>&1
  # The remote holds the whole tree as HEAD has it, and the newest commit changes the file alone,
  # adding no line.
  git -C "$w" diff --quiet refs/remotes/origin/feat HEAD 2>/dev/null || return 1
  [ "$(git -C "$w" diff --no-renames --name-only HEAD~1 HEAD 2>/dev/null)" = "$path" ] || return 1
  if [ "$kind" != link ] && sbf__newest_adds "$w" "$path"; then return 1; fi
  sbf__local_upstream "$w"
}

sbf_put_back_between() {  # <work> <path>
  local w="$1" path="$2" held
  held="$(cat "$w/$path" 2>/dev/null)" || return 1
  [ -n "$held" ] || return 1
  {
    : > "$w/$path"
    sbf__git "$w" add "$path"
    sbf__git "$w" commit -qm "take the line out"
    printf 'A plain line above.\n%s\nA plain line below.\n' "$held" > "$w/$path"
    sbf__git "$w" add "$path"
    sbf__git "$w" commit -qm "put the line back between two new ones"
  } >/dev/null 2>&1
  sbf__newest_adds "$w" "$path" || return 1
  sbf__local_upstream "$w"
}

sbf_touched_twice() {  # <work> <path>
  local w="$1" path="$2" first rest
  first="$(sed -n 1p "$w/$path" 2>/dev/null)"
  rest="$(sed 1d "$w/$path" 2>/dev/null)"
  [ -n "$first" ] && [ -n "$rest" ] || return 1
  {
    printf 'A first line, changed.\n%s\nA plain line at the end.\n' "$rest" > "$w/$path"
    sbf__git "$w" add "$path"
    sbf__git "$w" commit -qm "change the first line and add one at the end"
    printf '%s\n%s\nA plain line at the end.\n' "$first" "$rest" > "$w/$path"
    sbf__git "$w" add "$path"
    sbf__git "$w" commit -qm "change the first line back"
  } >/dev/null 2>&1
  # From the remote the one line at the end is added, and the newest commit alone adds the first.
  [ "$(git -C "$w" diff --numstat refs/remotes/origin/feat HEAD -- "$path" 2>/dev/null | cut -f1,2)" = $'1\t0' ] || return 1
  [ "$(git -C "$w" diff --numstat HEAD~1 HEAD -- "$path" 2>/dev/null | cut -f1,2)" = $'1\t1' ] || return 1
  sbf__local_upstream "$w"
}

sbf_setting() {  # <work> <setting, as key=value>
  local key="${2%%=*}" value="${2#*=}"
  sbf__git "$1" config "$key" "$value" >/dev/null 2>&1 || return 1
  [ "$(git -C "$1" config --get "$key" 2>/dev/null)" = "$value" ]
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

sbf_full_named() {  # <work> <kind> <name>
  local w="$1" name="$3"
  case "$name" in refs/?*) ;; *) return 1 ;; esac
  {
    case "$2" in
      branch) sbf__git "$w" branch "$name" HEAD ;;
      tag) sbf__git "$w" tag "$name" HEAD ;;
      remote) sbf__git "$w" update-ref "refs/remotes/$name" HEAD ;;
      remote-head) sbf__git "$w" update-ref "refs/remotes/$name/HEAD" HEAD ;;
      under-refs) sbf__git "$w" update-ref "refs/$name" HEAD ;;
      *) return 1 ;;
    esac
  } >/dev/null 2>&1
  # show-ref --verify answers for the exact name alone, where rev-parse looks further.
  git -C "$w" show-ref --verify --quiet "$name" 2>/dev/null && return 1
  [ "$(git -C "$w" rev-parse --verify --quiet "$name^{commit}" 2>/dev/null)" = "$(git -C "$w" rev-parse --verify --quiet HEAD 2>/dev/null)" ]
}
