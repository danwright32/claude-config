#!/usr/bin/env bash
#
# broken-readings-fixture.sh: the states a push gate's suite puts lib/two-base-readings.sh in to
# show that the gate refuses a push, naming the file, when it cannot load the whole of it
# (claude-config#3906).
#
# Sourced by test suites only. No hook uses it.
#
#   brf_copy <hooks dir> <the hook's file name> <state> <into>
#       makes <into>/<state>/ holding a copy of the hook beside a lib folder that links every
#       library of <hooks dir> but lib/two-base-readings.sh, which is put in the state, and prints
#       the copy's path. Returns 1 when the state could not be made, and 3 when this machine
#       cannot hold it (root reads a file that gives nobody permission), so a suite says the state
#       was not measured and never passes a row on a file that loaded.
#     whole       the file itself: the control, where the copy answers as the hook does
#     missing     no file
#     unreadable  the file, with no permission to read it
#     empty       a file of no bytes
#     hollow      a file that loads and defines another function
#     cut-mid     the file cut inside ps_base_readings, which does not parse
#     syntax      the file with a function that does not parse added at its end, so every function
#                 of the file is defined by the time the load fails
#     cut-after   the file cut where ps_base_readings ends, which loads and lacks what follows it
#     scope-empty no file, beside a lib/push-scope.sh of no bytes, which loads and defines nothing,
#                 so the hook has nothing to read a command with
#
#   BRF_BROKEN : every state of the file alone but whole, for a suite to loop over.

BRF_BROKEN="missing unreadable empty hollow cut-mid syntax cut-after"

brf_copy() {
  local dir="$1" hook="$2" state="$3" into="$4/$3" two=two-base-readings.sh f n real made
  real="$dir/lib/$two"
  made="$into/lib/$two"
  [ -f "$real" ] && [ -f "$dir/$hook" ] || return 1
  rm -rf "$into"
  mkdir -p "$into/lib" || return 1
  cp "$dir/$hook" "$into/$hook" || return 1
  for f in "$dir"/lib/*; do
    n="${f##*/}"
    [ "$n" = "$two" ] || ln -s "$f" "$into/lib/$n" || return 1
  done
  case "$state" in
    whole) cp "$real" "$made" || return 1 ;;
    missing) ;;
    unreadable)
      cp "$real" "$made" && chmod 000 "$made" || return 1
      [ ! -r "$made" ] || return 3 ;;
    empty) : > "$made" || return 1 ;;
    hollow) printf '%s\n' 'brf_another() { :; }' > "$made" || return 1 ;;
    cut-mid)
      awk '/^ps_base_readings\(\) *\{/ { seen = 1 } { print } seen && ++n >= 40 { exit }' "$real" > "$made" || return 1
      # A cut that still parses would be a file that loads, which is another state.
      grep -q '^ps_base_readings()' "$made" || return 1
      ! bash -n "$made" 2>/dev/null || return 1 ;;
    syntax)
      cp "$real" "$made" || return 1
      printf '%s\n' 'brf_unclosed() {' '  if true; then' >> "$made" || return 1
      ! bash -n "$made" 2>/dev/null || return 1 ;;
    cut-after)
      awk '{ print } /^ps_base_readings\(\) *\{/ { seen = 1 } seen && /^\}$/ { exit }' "$real" > "$made" || return 1
      # It must load, and be shorter than the file: a cut at the file's own end is the file.
      bash -n "$made" 2>/dev/null || return 1
      ! cmp -s "$real" "$made" || return 1 ;;
    scope-empty)
      rm -f "$into/lib/push-scope.sh" || return 1
      : > "$into/lib/push-scope.sh" || return 1 ;;
    *) return 1 ;;
  esac
  printf '%s' "$into/$hook"
}
