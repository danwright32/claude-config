# shellcheck shell=bash

locks_out(){
  local what="$1" path
  shift
  chmod 000 "$@" || return 0
  for path in "$@"; do
    if [ -d "$path" ]; then
      ls "$path" >/dev/null 2>&1 || continue
    else
      cat "$path" >/dev/null 2>&1 || continue
    fi
    chmod u+rwX "$@"
    echo "SUITE-PART-UNMEASURED $what: a file or folder with no permissions is still readable to this user (root?)"
    return 1
  done
  return 0
}
