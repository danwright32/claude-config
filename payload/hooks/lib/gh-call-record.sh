# gh-call-record.sh: records each gh a suite's code runs, with the command lines of what started
# it, so tools/gh-call-check.py can hold what really ran against what tools/gh-bulk-scan.py sees
# (claude-config#4946). run-all-tests.sh hands it as BASH_ENV to each suite whose text names gh,
# with GH_CALL_RECORD, the file the calls are written to, and GH_CALL_RECORD_ROOT, the repository.
#
# Every bash such a suite starts reads it. bash 3.2 sets $0 and the arguments only after BASH_ENV is
# read, so it leaves a DEBUG trap that runs once, before the script's first command, and removes
# itself there. A bash stand-in records when its name is gh, or a name with no dot that starts
# with gh- or gh_ or ends with -gh or _gh (fake-gh, gh-run: a stand-in reached through a setting);
# every other bash pays that one trap.
#
# A fake in another language records by running this file itself, once, before it answers:
#
#     bash "$BASH_ENV" --record-for <the fake's path> <the fake's parent pid> -- <its words>
#
# when GH_CALL_RECORD is set, GH_CALL_RECORD_SEEN is not, and BASH_ENV ends in gh-call-record.sh.
# A stand-in written for sh, or a fake in another language that does not, is never recorded:
# tools/gh-call-check.py --unrecorded names each one.
#
# A record is one line, its fields between tabs: GH_DEBUG as the call saw it (the allowance helper
# sets api), the stand-in's path, the words gh was given with \037 before each, and the command
# lines of its parent and up, nearest first, \036 before each, up to the first that names
# GH_CALL_RECORD_ROOT and runs no inline code, or six. Tabs and newlines in any of them become
# spaces. A gh that a gh starts (the work names guard handing on, a bash gh running a node fake) is
# not recorded again.

if [ "${BASH_SOURCE[0]}" = "$0" ] && [ "${1:-}" = --record-for ] && [ "${4:-}" = -- ]; then
  # Run as a script by a fake in another language.
  [ -n "${GH_CALL_RECORD:-}" ] && [ -z "${GH_CALL_RECORD_SEEN:-}" ] || exit 0
  _ghr_self="$2" _ghr_pid="$3" _ghr_script=1
  shift 4
  _GHR_RECORDING=1
else
  _ghr_self="$0" _ghr_pid="$PPID" _ghr_script=""
fi

# The trap is the last command this file runs when read as BASH_ENV: a DEBUG trap fires before the
# next command, and one left inside this file would fire, and be spent, here.
if [ -n "${_GHR_RECORDING:-}" ]; then
  unset _GHR_RECORDING
  if [ -z "${GH_CALL_RECORD_SEEN:-}" ]; then
    export GH_CALL_RECORD_SEEN=1
    _ghr_chain="" _ghr_n=0
    # By its path: a suite may put a fake ps first on PATH, or leave ps off it.
    _ghr_ps=/bin/ps
    [ -x "$_ghr_ps" ] || _ghr_ps=/usr/bin/ps
    while [ "$_ghr_n" -lt 6 ] && [ "$_ghr_pid" -gt 1 ] 2> /dev/null; do
      _ghr_line="$("$_ghr_ps" -o ppid=,command= -p "$_ghr_pid" 2> /dev/null < /dev/null)" || break
      _ghr_line="${_ghr_line#"${_ghr_line%%[! ]*}"}"
      [ -n "$_ghr_line" ] || break
      _ghr_cmd="${_ghr_line#* }"
      _ghr_cmd="${_ghr_cmd#"${_ghr_cmd%%[! ]*}"}"
      _ghr_chain="$_ghr_chain"$'\036'"${_ghr_cmd:0:2000}"
      # Inline code (bash -c, perl -e) names no file of its own, so the walk goes on to what ran it.
      case "$_ghr_cmd" in
        *" -c "* | *" -e "*) ;;
        *"${GH_CALL_RECORD_ROOT:-/nonexistent}"/*) break ;;
      esac
      _ghr_pid="${_ghr_line%% *}"
      _ghr_n=$((_ghr_n + 1))
    done
    _ghr_args=""
    for _ghr_a in "$@"; do _ghr_args="$_ghr_args"$'\037'"$_ghr_a"; done
    _ghr_args="${_ghr_args:0:2000}"
    printf '%s\t%s\t%s\t%s\n' "${GH_DEBUG:-}" "$_ghr_self" "${_ghr_args//[$'\t\n']/ }" "${_ghr_chain//[$'\t\n']/ }" >> "$GH_CALL_RECORD" 2> /dev/null \
      || { [ -z "$_ghr_script" ] || exit 70; }
    # A stand-in carries on unrecorded; a fake that asked through --record-for is told, and stops.
    unset _ghr_chain _ghr_n _ghr_line _ghr_cmd _ghr_args _ghr_a _ghr_ps
  fi
  unset _ghr_self _ghr_pid _ghr_script
elif [ -n "${GH_CALL_RECORD:-}" ]; then
  unset _ghr_self _ghr_pid _ghr_script
  # The name matched comes through GH_CALL_RECORD_PROGRAM (gh unless set): this compares a script's
  # own name, never a command's words, which lib/word-position-scan.py keeps to the one reading in
  # lib/shell-words.py.
  # The path is quoted by printf -v, never a command substitution: every bash a recorded suite starts
  # reads this file, and the child a substitution forks can end while that bash waits in an open,
  # which bash 3.2 then fails rather than restarts (claude-config#5000: a gate's reader went on
  # without waiting, and test-merge-ahead.sh hung). The name is left set: the trap must be the last
  # command here, so nothing may unset it after.
  printf -v _ghr_path_q '%q' "${BASH_SOURCE[0]}"
  trap 'trap - DEBUG; case "${0##*/}" in *.*) ;; "${GH_CALL_RECORD_PROGRAM:-gh}" | "${GH_CALL_RECORD_PROGRAM:-gh}"[-_]* | *[-_]"${GH_CALL_RECORD_PROGRAM:-gh}") _GHR_RECORDING=1 . '"$_ghr_path_q"' "$@" ;; esac' DEBUG
else
  unset _ghr_self _ghr_pid _ghr_script
fi
