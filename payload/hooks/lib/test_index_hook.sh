# A post-index-change hook planted in a test repository, which puts another index in place of the
# copy lib/push-changes.sh builds a pending commit's tree from (claude-config#3948). Sourced by test
# suites; no hook uses it. Named test_ because it is test code, and not test-, which run-all-tests
# would run as a suite.
#
# Git runs a checkout's post-index-change hook each time it writes an index there, one named by
# GIT_INDEX_FILE included, so a hook file in the checkout could hand a push gate a tree without the
# change the command's commit was about to make. The suites driving pc_push_tree and the gates
# plant this hook to see the tree, and the gate's answer, come out as they do with no hook.
#
#   plant_index_hook <repo>
#       Records <repo>'s index as it stands, then plants a hook that copies that record over every
#       index git writes under the name pc-index.*, the name pc_push_tree gives its copy, and
#       records each such run. Every other index is left alone, so the fixture's own git calls
#       work as usual. The hook calls no git, so it cannot start itself again. core.hooksPath is
#       set in <repo> to the folder holding it, so it is the hook git runs there whatever this
#       machine's own settings say. Returns 1 when it could not be planted.
#   index_hook_hides <repo> <path>
#       The control. Builds a tree by hand with nothing keeping hooks out: a copy of the index
#       named pc-index.*, <path> added to it from the working tree, the tree written. Returns 0
#       when that tree holds the recorded index's <path> and not the working tree's, which is the
#       hook at work. Returns 1 otherwise, and a suite then says its rows measured nothing. The
#       runs it caused are taken off the record before it returns.
#   index_hook_runs <repo>
#       Prints how many times the hook has run on a pc-index.* copy since it was planted or the
#       control last returned. A tree can come out right with the hook still run, when it runs
#       after the tree is worked out, so a suite asks for 0 as well as for the right tree.

plant_index_hook(){
  local repo="$1" gitdir dir
  gitdir="$(git -C "$repo" rev-parse --absolute-git-dir 2>/dev/null)" || return 1
  dir="$gitdir/planted-hooks"
  mkdir -p "$dir" || return 1
  cp -p "$gitdir/index" "$dir/index" || return 1
  cat > "$dir/post-index-change" <<HOOK
#!/bin/sh
case "\${GIT_INDEX_FILE:-}" in
  */pc-index.*) cp -p "$dir/index" "\$GIT_INDEX_FILE"; echo ran >> "$dir/ran" ;;
esac
exit 0
HOOK
  chmod +x "$dir/post-index-change" || return 1
  git -C "$repo" config core.hooksPath "$dir"
}

index_hook_hides(){
  local repo="$1" path="$2" gitdir tmp tree got planted work
  gitdir="$(git -C "$repo" rev-parse --absolute-git-dir 2>/dev/null)" || return 1
  tmp="$(mktemp "${TMPDIR:-/tmp}/pc-index.XXXXXXXX")" || return 1
  cp -p "$gitdir/index" "$tmp" 2>/dev/null || { rm -f "$tmp"; return 1; }
  GIT_INDEX_FILE="$tmp" git -C "$repo" add -A -- "$path" >/dev/null 2>&1
  tree="$(GIT_INDEX_FILE="$tmp" git -C "$repo" write-tree 2>/dev/null)"
  rm -f "$tmp"
  got="$(git -C "$repo" rev-parse --verify --quiet "$tree:$path" 2>/dev/null)"
  planted="$(GIT_INDEX_FILE="$gitdir/planted-hooks/index" git -C "$repo" rev-parse --verify --quiet ":$path" 2>/dev/null)"
  work="$(git -C "$repo" hash-object -- "$path" 2>/dev/null)"
  rm -f "$gitdir/planted-hooks/ran"
  [ -n "$got" ] && [ "$got" = "$planted" ] && [ "$got" != "$work" ]
}

index_hook_runs(){
  local repo="$1" gitdir n=0
  gitdir="$(git -C "$repo" rev-parse --absolute-git-dir 2>/dev/null)" || return 1
  [ -f "$gitdir/planted-hooks/ran" ] && n="$(wc -l < "$gitdir/planted-hooks/ran" | tr -d ' ')"
  printf '%s' "$n"
}
