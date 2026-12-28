#!/bin/bash
# hooks-without.sh: for a suite, a copy of this hooks folder in which one library is gone, or cut
# short above its code, so the suite can ask a gate there the call it asks the gate here
# (claude-config#5178). Source it; it defines one function.
#
#   hooks_without DEST LIB [cut]   copies every hook, and every folder beside them but the
#                                  fixtures, to DEST, without the suites. Then lib/LIB is removed
#                                  there, or with cut is left holding only the comment lines and
#                                  blank lines it opens with: a file that sources cleanly and
#                                  defines nothing, as one whose write was cut short does.
#
# Exit 1, with the reason on stderr, when the copy could not be made, when the hooks folder holds
# no lib/LIB, or when a cut left the file as long as it was. A row asked of a copy that still
# holds the whole library would pass for the wrong reason, so a suite fails on that exit.
#
# Its names carry a prefix of their own: the Slack drafts gate counts every name a sourced file
# binds as unknown from then on, and a suite's own names must stay known to it.
hooks_without() {
  local _hw_src _hw_dest="$1" _hw_lib="$2" _hw_how="${3:-gone}" _hw_f _hw_was _hw_is
  _hw_src="${BASH_SOURCE[0]%/*}"; [ "$_hw_src" != "${BASH_SOURCE[0]}" ] || _hw_src=.
  _hw_src="$_hw_src/.."
  [ -f "$_hw_src/lib/$_hw_lib" ] || { echo "hooks_without: no lib/$_hw_lib in the hooks folder" >&2; return 1; }
  mkdir -p "$_hw_dest" || { echo "hooks_without: could not make $_hw_dest" >&2; return 1; }
  for _hw_f in "$_hw_src"/*; do
    case "${_hw_f##*/}" in test-*|*-fixtures) continue ;; esac
    cp -R "$_hw_f" "$_hw_dest/" || { echo "hooks_without: could not copy ${_hw_f##*/}" >&2; return 1; }
  done
  case "$_hw_how" in
    gone)
      rm -f "$_hw_dest/lib/$_hw_lib"
      [ ! -e "$_hw_dest/lib/$_hw_lib" ] || { echo "hooks_without: lib/$_hw_lib is still in the copy" >&2; return 1; } ;;
    cut)
      awk '/^[[:space:]]*(#|$)/ { print; next } { exit }' "$_hw_src/lib/$_hw_lib" > "$_hw_dest/lib/$_hw_lib" \
        || { echo "hooks_without: could not cut lib/$_hw_lib" >&2; return 1; }
      _hw_was="$(wc -l < "$_hw_src/lib/$_hw_lib")"; _hw_is="$(wc -l < "$_hw_dest/lib/$_hw_lib")"
      [ "$_hw_is" -gt 0 ] && [ "$_hw_is" -lt "$_hw_was" ] \
        || { echo "hooks_without: a cut of lib/$_hw_lib left $_hw_is of its $_hw_was lines, which is no cut short file" >&2; return 1; } ;;
    *) echo "hooks_without: the third word is cut or nothing, not $_hw_how" >&2; return 1 ;;
  esac
}
