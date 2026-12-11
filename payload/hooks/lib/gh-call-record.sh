# gh-call-record.sh: records each gh a suite's code runs, with the command lines of what started
# it, so tools/gh-call-check.py can hold what really ran against what tools/gh-bulk-scan.py sees
# (claude-config#4946). run-all-tests.sh hands it as BASH_ENV to each suite whose text names gh,
# with GH_CALL_RECORD, the file the calls are written to, and GH_CALL_RECORD_ROOT, the repository.
#
# Every bash such a suite starts reads it. bash 3.2 sets $0 and the arguments only after BASH_ENV is
# read, so it leaves a DEBUG trap that runs once, before the script's first command, and removes
# itself there. Only a bash named gh, a stand-in, records; every other bash pays that one trap.
# A stand-in written for sh, or in another language, is never recorded: tools/gh-call-check.py
# --unrecorded names each one a suite writes.
#
# A record is one line, its fields between tabs: GH_DEBUG as the call saw it (the allowance helper
# sets api), the stand-in's path, the words gh was given with \037 before each, and the command
# lines of its parent and up, nearest first, \036 before each, up to the first that names
# GH_CALL_RECORD_ROOT and runs no inline code, or six. Tabs and newlines in any of them become spaces. A gh that a gh starts
# (the work names guard handing on) is not recorded again.

# The trap is the last command this file runs when read as BASH_ENV: a DEBUG trap fires before the
# next command, and one left inside this file would fire, and be spent, here.
if [ -n "${_GHR_RECORDING:-}" ]; then
  unset _GHR_RECORDING
  if [ -z "${GH_CALL_RECORD_SEEN:-}" ]; then
    export GH_CALL_RECORD_SEEN=1
    _ghr_pid="$PPID" _ghr_chain="" _ghr_n=0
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
    printf '%s\t%s\t%s\t%s\n' "${GH_DEBUG:-}" "$0" "${_ghr_args//[$'\t\n']/ }" "${_ghr_chain//[$'\t\n']/ }" >> "$GH_CALL_RECORD" 2> /dev/null || true
    unset _ghr_pid _ghr_chain _ghr_n _ghr_line _ghr_cmd _ghr_args _ghr_a _ghr_ps
  fi
elif [ -n "${GH_CALL_RECORD:-}" ]; then
  # The name recorded comes through GH_CALL_RECORD_PROGRAM (gh unless set): this compares a
  # script's own name, never a command's words, which lib/word-position-scan.py keeps to the one
  # reading in lib/shell-words.py.
  trap 'trap - DEBUG; [ "${0##*/}" != "${GH_CALL_RECORD_PROGRAM:-gh}" ] || _GHR_RECORDING=1 . '"$(printf '%q' "${BASH_SOURCE[0]}")"' "$@"' DEBUG
fi
