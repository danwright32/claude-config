# gh-call-record-run.sh: run-all-tests.sh's side of holding the gh calls the suites really make
# against the bulk read scan (claude-config#4946). Sourced by the runner; the recording itself is
# lib/gh-call-record.sh, which each recorded suite reads as BASH_ENV.
#
#   ghr_setup ROOT SELF_DIR  sets GHR_CHECK to ROOT's tools/gh-call-check.py, or to nothing where
#                            ROOT carries no check, and clears what an outer run's recording left
#                            in the environment, so a run inside a recorded suite (one testing the
#                            runner) writes nothing into that suite's record.
#   ghr_named SUITE...       sets GHR_NAMED to the suites whose text names gh, one a line. A suite
#                            that never names gh puts no stand-in gh on the path, so is never armed.
#   ghr_arm SUITE FILE       in the suite's own subshell, before it starts: makes FILE and exports
#                            the recording to it, when the suite is named.
#   ghr_check WORK           runs the check over every WORK/*.ghrec and prints what it found, and
#                            nothing when no suite was armed; returns 1 on a miss, or when the check
#                            could not run, else 0. A flake recheck records to a file named outside
#                            that pattern (run-all-tests.sh, suite_start), so its calls, made by the
#                            same suite as its first run's, are not counted a second time.

ghr_setup(){
  GHR_CHECK=""
  GHR_ROOT="$1"
  GHR_RECORDER="$2/lib/gh-call-record.sh"
  if [ -n "$1" ] && [ -f "$1/tools/gh-call-check.py" ] && [ -f "$GHR_RECORDER" ]; then
    GHR_CHECK="$1/tools/gh-call-check.py"
  fi
  case "${BASH_ENV:-}" in */gh-call-record.sh) unset BASH_ENV ;; esac
  unset GH_CALL_RECORD GH_CALL_RECORD_ROOT GH_CALL_RECORD_SEEN
}

ghr_named(){
  GHR_NAMED=""
  [ -n "${GHR_CHECK:-}" ] && [ "$#" -gt 0 ] || return 0
  GHR_NAMED="$(grep -l -w gh -- "$@" 2> /dev/null)"
  return 0
}

ghr_arm(){
  [ -n "${GHR_CHECK:-}" ] || return 0
  case $'\n'"${GHR_NAMED:-}"$'\n' in
    *$'\n'"$1"$'\n'*) : > "$2"; export BASH_ENV="$GHR_RECORDER" GH_CALL_RECORD="$2" GH_CALL_RECORD_ROOT="$GHR_ROOT" ;;
  esac
  return 0
}

ghr_check(){
  [ -n "${GHR_CHECK:-}" ] || return 0
  local files=() f out rc
  for f in "$1"/*.ghrec; do [ -e "$f" ] && files+=("$f"); done
  # No file: no suite this run names gh, so none was armed and there is nothing to say. An armed
  # suite always leaves one, empty when it ran no gh, and the check says when all were empty.
  [ "${#files[@]}" -gt 0 ] || return 0
  out="$(python3 "$GHR_CHECK" "$GHR_ROOT" "${files[@]}" 2>&1)"; rc=$?
  printf '%s\n' "$out" | grep -v '^test code: '
  # Python exits 1 on an error the check could not catch itself, the same code as a miss, so a 1
  # counts as misses only when a miss is printed.
  case "$rc" in
    0) return 0 ;;
    1) case $'\n'"$out" in
         *$'\n''MISS: '*) ;;
         *) echo "GH CALL CHECK CRASHED (exit 1, naming no MISS), so the gh calls the suites made were not checked."
            return 1 ;;
       esac
       echo "  Each MISS is a gh call a suite made from code tools/gh-bulk-scan.py does not see run gh with that word, so a bulk read there would pass the scan. Teach the scan the shape, or route the call through payload/hooks/lib/gh-allowance.sh." ;;
    3) echo "GH CALL CHECK CRASHED (exit 3), so the gh calls the suites made were not checked." ;;
    *) echo "GH CALL CHECK COULD NOT RUN (exit $rc), so the gh calls the suites made were not checked." ;;
  esac
  return 1
}
