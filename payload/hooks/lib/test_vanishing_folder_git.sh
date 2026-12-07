# A stand in for git that takes one folder away as soon as a push hook has asked it for the top of
# the repository, and passes every call to the real git (claude-config#4050). Sourced by test
# suites; no hook uses it. Named test_ because it is test code, and not test-, which run-all-tests
# would run as a suite.
#
# A push hook enters the folder the command runs in, keeps it, asks git for the top and stands
# there. It goes back to the folder it kept for one reading, the paths a git add names. A folder
# that is gone by then cannot be made by a fixture, because the hook's first cd would fail instead,
# so this stand in removes it between the two: on the hook's own `git rev-parse --show-toplevel`,
# with no option before the subcommand, which is not how lib/push-scope.sh asks (it names the
# folder with -C).
#
#   vanishing_folder_git <dir> <folder>
#       writes <dir>/git. The folder is renamed to <folder>.gone, never deleted, and only once.
#       Returns 1 when no real git is on the PATH, or the folder is not an absolute path.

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
