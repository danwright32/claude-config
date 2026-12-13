# Stand ins for git that fail a push hook at the one step it takes between entering the folder the
# command runs in and standing at the top of the repository (claude-config#4050). Sourced by test
# suites; no hook uses it. Named test_ because it is test code, and not test-, which run-all-tests
# would run as a suite.
#
# A push hook enters the folder the command runs in, keeps it, asks git for the top and stands
# there. Both stand ins act on the hook's own `git rev-parse --show-toplevel`, with no option before
# the subcommand, which is not how lib/push-scope.sh asks (it names the folder with -C), and pass
# every other call to the real git. Each returns 1 when no real git is on the PATH.
#
#   vanishing_folder_git <dir> <folder>
#       writes <dir>/git, which answers that call and then takes <folder> away, so the hook finds
#       the top and cannot go back to the folder it kept. A fixture cannot make that folder gone,
#       because the hook's first cd would fail instead. The folder is renamed to <folder>.gone,
#       never deleted, and only once. Returns 1 when the folder is not an absolute path.
#
#   topless_git <dir>
#       writes <dir>/git, which fails that call as git does outside a work tree (its own kind of
#       error, exit 128), so the hook has entered a work tree and cannot find its top.

vanishing_folder_git(){
  local dir="$1" gone="$2" real
  real="$(command -v git 2>/dev/null)" || return 1
  case "$gone" in /*/*) ;; *) return 1 ;; esac
  mkdir -p "$dir" || return 1
  cat > "$dir/git" <<STUB
#!/usr/bin/env bash
if [ "\${1:-}" = rev-parse ] && [ "\${2:-}" = --show-toplevel ] && [ "\$#" -eq 2 ]; then
  "$real" "\$@"; rc=\$?
  [ -d "$gone" ] && mv "$gone" "$gone.gone"
  exit \$rc
fi
exec "$real" "\$@"
STUB
  chmod +x "$dir/git"
}

topless_git(){
  local dir="$1" real
  real="$(command -v git 2>/dev/null)" || return 1
  mkdir -p "$dir" || return 1
  cat > "$dir/git" <<STUB
#!/usr/bin/env bash
if [ "\${1:-}" = rev-parse ] && [ "\${2:-}" = --show-toplevel ] && [ "\$#" -eq 2 ]; then
  echo "fatal: the top could not be named (a stand in from lib/test_push_hook_git.sh)" >&2
  exit 128
fi
exec "$real" "\$@"
STUB
  chmod +x "$dir/git"
}
